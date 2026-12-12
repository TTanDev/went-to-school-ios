import Foundation
import Security

enum EcardQueryMode: String {
    case login
    case publicQuery
}

/// 缴费一卡通状态与本地持久化（凭据存 iOS Keychain，宿舍号与最近电量读数存 UserDefaults）。
///
/// 两种查询方式：
/// - `.login`：直连学校一卡通，需要学号密码，可静默刷新；
/// - `.publicQuery`：免登录公共端点，只能手动刷新。
@MainActor
final class EcardStore: ObservableObject {
    static let shared = EcardStore()

    @Published private(set) var isLoggedIn: Bool = false
    @Published private(set) var username: String = ""
    @Published private(set) var roomNo: String = ""
    @Published private(set) var reading: ElectricityReading?
    @Published private(set) var previousReading: ElectricityReading?
    @Published private(set) var queryMode: EcardQueryMode = .login
    @Published private(set) var silentRefreshEnabled: Bool = true
    @Published private(set) var publicEndpointReady: Bool = false
    @Published private(set) var quotaCooldownUntil: Date?
    @Published private(set) var loading: Bool = false
    @Published private(set) var errorMessage: String?

    /// 与上一次成功查询相比的变化量；首次查询或换过宿舍时不显示
    var deltaText: String? {
        guard let current = reading, let previous = previousReading,
              previous.roomNo == current.roomNo,
              let cur = current.numericValue, let prev = previous.numericValue else { return nil }
        let diff = cur - prev
        if diff > 0.005 { return String(format: "+%.2f度", diff) }
        if diff < -0.005 { return String(format: "-%.2f度", -diff) }
        return "±0.00度"
    }

    private var cachedSession: EcardSession?
    private var cachedPublicBase: String?
    private var lastSilentRefreshAt: Date?
    private let minSilentInterval: TimeInterval = 15 * 60
    private let freshWindow: TimeInterval = 10
    private let eagerWindow: TimeInterval = 10 * 60

    private let defaults = UserDefaults.standard
    private let keychainService = "com.hualala.wenttoschool.ecard"
    private let keyRoom = "wts_ecard_room"
    private let keyReading = "wts_ecard_reading_v1"
    private let keyPreviousReading = "wts_ecard_previous_reading_v1"
    private let keyQueryMode = "wts_ecard_query_mode"
    private let keySilent = "wts_ecard_silent_refresh"
    private let keyPublicBase = "wts_ecard_public_base"
    private let keyCooldownUntil = "wts_ecard_quota_cooldown_until"
    private let keyLastManualQueryAt = "wts_ecard_last_manual_query_at"
    private let keyLastManualSuccessAt = "wts_ecard_last_manual_success_at"

    private init() {
        loadLocal()
    }

    private func loadLocal() {
        if let savedUser = readKeychain(account: "username"), !savedUser.isEmpty,
           let savedPass = readKeychain(account: "password"), !savedPass.isEmpty {
            username = savedUser
            isLoggedIn = true
        }
        roomNo = defaults.string(forKey: keyRoom) ?? ""
        if let data = defaults.data(forKey: keyReading),
           let decoded = try? JSONDecoder().decode(ElectricityReading.self, from: data) {
            reading = decoded
        }
        if let data = defaults.data(forKey: keyPreviousReading),
           let decoded = try? JSONDecoder().decode(ElectricityReading.self, from: data) {
            previousReading = decoded
        }
        queryMode = EcardQueryMode(rawValue: defaults.string(forKey: keyQueryMode) ?? "") ?? .login
        silentRefreshEnabled = defaults.object(forKey: keySilent) as? Bool ?? true
        cachedPublicBase = defaults.string(forKey: keyPublicBase)
        publicEndpointReady = cachedPublicBase != nil
        if let ts = defaults.object(forKey: keyCooldownUntil) as? Date, ts > Date() {
            quotaCooldownUntil = ts
        } else {
            defaults.removeObject(forKey: keyCooldownUntil)
        }
    }

    /// 已保存的一卡通密码，仅用于在登录页回填输入框
    var savedPassword: String { readKeychain(account: "password") ?? "" }

    func setQueryMode(_ mode: EcardQueryMode) {
        guard mode != queryMode else { return }
        queryMode = mode
        defaults.set(mode.rawValue, forKey: keyQueryMode)
        errorMessage = nil
        publicEndpointReady = cachedPublicBase != nil
    }

    func setSilentRefreshEnabled(_ enabled: Bool) {
        silentRefreshEnabled = enabled
        defaults.set(enabled, forKey: keySilent)
    }

    func login(username: String, password: String, room: String?) async throws {
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = room?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        loading = true
        errorMessage = nil
        defer { loading = false }

        let client = EcardClient()
        let session = try await client.loginAndPrepare(username: u, password: password)
        saveKeychain(account: "username", value: u)
        saveKeychain(account: "password", value: password)
        self.username = u
        self.isLoggedIn = true
        self.cachedSession = session
        self.queryMode = .login
        defaults.set(EcardQueryMode.login.rawValue, forKey: keyQueryMode)

        let effectiveRoom = !r.isEmpty ? r : self.roomNo
        if !effectiveRoom.isEmpty {
            self.roomNo = effectiveRoom
            defaults.set(effectiveRoom, forKey: keyRoom)
            do {
                let res = try await client.queryElectricity(session: session, room: effectiveRoom)
                saveReading(res)
            } catch {
                // 登录成功但房间号查不到时，仍保留登录态并在卡片里提示错误
                errorMessage = error.localizedDescription
            }
        }
    }

    func updateRoomAndQuery(_ newRoom: String) async {
        let trimmed = newRoom.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let changed = trimmed != roomNo
        roomNo = trimmed
        defaults.set(trimmed, forKey: keyRoom)
        if changed {
            // 换宿舍后旧读数与差值都不再对应当前宿舍，先清掉避免卡片顶着旧数据
            reading = nil
            previousReading = nil
            defaults.removeObject(forKey: keyReading)
            defaults.removeObject(forKey: keyPreviousReading)
        }
        errorMessage = nil
        await refresh()
    }

    /// 「获取接口」：拉端点列表并探测出第一个可用端点（端点地址不展示给用户）
    @discardableResult
    func preparePublicEndpoint() async -> Bool {
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            let base = try await PublicElectricityClient.resolveEndpoint()
            cachedPublicBase = base
            defaults.set(base, forKey: keyPublicBase)
            publicEndpointReady = true
            return true
        } catch {
            applyPublicError(error)
            return false
        }
    }

    func refreshSilentlyIfNeeded(force: Bool = false) async {
        guard silentRefreshEnabled, queryMode == .login else { return }
        guard isLoggedIn else { return }
        let targetRoom = roomNo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetRoom.isEmpty, !loading else { return }
        let now = Date()
        if !force, let last = lastSilentRefreshAt, now.timeIntervalSince(last) < minSilentInterval {
            return
        }
        lastSilentRefreshAt = now
        await refresh(silent: true)
    }

    func refresh(silent: Bool = false) async {
        if queryMode == .publicQuery {
            await queryPublic()
            return
        }
        guard isLoggedIn else { return }
        let targetRoom = roomNo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetRoom.isEmpty else {
            if !silent { errorMessage = "请先设置宿舍号（如 1-101）" }
            return
        }
        guard !loading else { return }
        loading = true
        if !silent { errorMessage = nil }
        defer { loading = false }

        do {
            if let session = cachedSession {
                do {
                    let client = EcardClient(initialCookies: session.cookies)
                    let res = try await client.queryElectricity(session: session, room: targetRoom)
                    lastSilentRefreshAt = Date()
                    saveReading(res)
                    return
                } catch EcardError.roomNotFound(let r) {
                    throw EcardError.roomNotFound(r)
                } catch {
                    // 会话过期或网络抖动，清会话并自动用钥匙串凭据重登一次
                    cachedSession = nil
                }
            }

            guard let u = readKeychain(account: "username"), !u.isEmpty,
                  let p = readKeychain(account: "password"), !p.isEmpty else {
                throw EcardError.sessionExpired
            }
            let client = EcardClient()
            let session = try await client.loginAndPrepare(username: u, password: p)
            cachedSession = session
            let res = try await client.queryElectricity(session: session, room: targetRoom)
            lastSilentRefreshAt = Date()
            saveReading(res)
        } catch {
            if !silent || reading == nil {
                errorMessage = error.localizedDescription
            }
        }
    }

    @discardableResult
    private func queryPublic() async -> Bool {
        let room = roomNo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !room.isEmpty else {
            errorMessage = "请先设置宿舍号（如 1-101）"
            return false
        }
        let now = Date()
        if let until = quotaCooldownUntil, until > now {
            let minutes = Int(until.timeIntervalSince(now) / 60) + 1
            errorMessage = "当前查询人数过多，请 \(minutes) 分钟后再试"
            return false
        }
        let fresh = nextFresh(now)
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            let result = try await PublicElectricityClient.query(room: room, fresh: fresh, preferredBase: cachedPublicBase)
            cachedPublicBase = result.baseURL
            defaults.set(result.baseURL, forKey: keyPublicBase)
            publicEndpointReady = true
            saveReading(result.reading)
            defaults.set(Date().timeIntervalSince1970, forKey: keyLastManualSuccessAt)
            return true
        } catch {
            applyPublicError(error)
            return false
        }
    }

    /// 免登录端点有 30 秒缓存：上一次手动查询成功后 10 秒内再次手动刷新，说明用户着急核对余额，
    /// 此时带 fresh=true 跳过缓存；超过 10 分钟没有任何查询就回到默认（走缓存）。
    private func nextFresh(_ now: Date) -> Bool {
        let lastQueryAt = defaults.double(forKey: keyLastManualQueryAt)
        var lastSuccessAt = defaults.double(forKey: keyLastManualSuccessAt)
        if now.timeIntervalSince1970 - lastQueryAt > eagerWindow {
            lastSuccessAt = 0
        }
        defaults.set(now.timeIntervalSince1970, forKey: keyLastManualQueryAt)
        defaults.set(lastSuccessAt, forKey: keyLastManualSuccessAt)
        return lastSuccessAt > 0 && now.timeIntervalSince1970 - lastSuccessAt <= freshWindow
    }

    private func applyPublicError(_ error: Error) {
        if let publicError = error as? PublicQueryError {
            if publicError.retryAfterSeconds > 0 {
                let until = Date().addingTimeInterval(TimeInterval(publicError.retryAfterSeconds))
                quotaCooldownUntil = until
                defaults.set(until, forKey: keyCooldownUntil)
            }
            if publicError.endpointUnusable {
                cachedPublicBase = nil
                defaults.removeObject(forKey: keyPublicBase)
            }
            publicEndpointReady = cachedPublicBase != nil
            errorMessage = publicError.message
        } else {
            errorMessage = error.localizedDescription
        }
    }

    func logout() {
        deleteKeychain(account: "username")
        deleteKeychain(account: "password")
        defaults.removeObject(forKey: keyRoom)
        defaults.removeObject(forKey: keyReading)
        defaults.removeObject(forKey: keyPreviousReading)
        defaults.removeObject(forKey: keyLastManualQueryAt)
        defaults.removeObject(forKey: keyLastManualSuccessAt)
        cachedSession = nil
        username = ""
        roomNo = ""
        reading = nil
        previousReading = nil
        errorMessage = nil
        isLoggedIn = false
    }

    /// 写入一次成功查询的结果：旧的当前值降为「上一次」，再往前的记录只在这一步才被丢弃，
    /// 查询失败时两份记录都原样保留。
    private func saveReading(_ r: ElectricityReading) {
        let old = reading
        let previous = (old != nil && old?.roomNo == r.roomNo) ? old : nil
        reading = r
        previousReading = previous
        errorMessage = nil
        if let data = try? JSONEncoder().encode(r) {
            defaults.set(data, forKey: keyReading)
        }
        if let previous, let data = try? JSONEncoder().encode(previous) {
            defaults.set(data, forKey: keyPreviousReading)
        } else {
            defaults.removeObject(forKey: keyPreviousReading)
        }
    }

    // MARK: - Keychain

    private func saveKeychain(account: String, value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    private func readKeychain(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func deleteKeychain(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
