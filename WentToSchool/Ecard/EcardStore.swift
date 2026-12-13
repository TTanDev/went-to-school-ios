import Foundation
import Security
import WidgetKit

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
    @Published private(set) var historyByRoom: [String: [ElectricityHistoryPoint]] = [:]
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
    private let keyHistoryByRoom = "wts_ecard_history_by_room_v1"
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
        if let data = defaults.data(forKey: keyHistoryByRoom),
           let decoded = try? JSONDecoder().decode([String: [ElectricityHistoryPoint]].self, from: data) {
            historyByRoom = decoded
        }
        // 迁移：旧版已有读数但历史表为空时补录进去
        var migrated = false
        for r in [previousReading, reading].compactMap({ $0 }) {
            let key = r.roomNo.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty, let val = r.numericValue, val.isFinite, (historyByRoom[key] ?? []).isEmpty {
                historyByRoom[key] = [ElectricityHistoryPoint(value: val, recordedAt: r.updatedAt)]
                migrated = true
            }
        }
        if migrated { persistHistory() }
        queryMode = EcardQueryMode(rawValue: defaults.string(forKey: keyQueryMode) ?? "") ?? .login
        silentRefreshEnabled = defaults.object(forKey: keySilent) as? Bool ?? true
        cachedPublicBase = defaults.string(forKey: keyPublicBase)
        publicEndpointReady = cachedPublicBase != nil
        if let ts = defaults.object(forKey: keyCooldownUntil) as? Date, ts > Date() {
            quotaCooldownUntil = ts
        } else {
            defaults.removeObject(forKey: keyCooldownUntil)
        }
        absorbWidgetRecords()
        syncToWidget(reload: false)
    }

    /// 已保存的一卡通密码，仅用于在登录页回填输入框
    var savedPassword: String { readKeychain(account: "password") ?? "" }

    func setQueryMode(_ mode: EcardQueryMode) {
        guard mode != queryMode else { return }
        queryMode = mode
        defaults.set(mode.rawValue, forKey: keyQueryMode)
        errorMessage = nil
        publicEndpointReady = cachedPublicBase != nil
        syncToWidget(reload: true)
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
        syncToWidget(reload: true)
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
        // 先吸收小组件在后台 6 小时整点刚拉取的读数，避免主 App 重复静默刷新
        absorbWidgetRecords()
        guard silentRefreshEnabled else { return }
        if queryMode == .login {
            guard isLoggedIn else { return }
        }
        let targetRoom = roomNo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetRoom.isEmpty, !loading else { return }
        let now = Date()
        if !force {
            if ElectricityWidgetStore.isRefreshInFlight(for: targetRoom, now: now) { return }
            let latestSuccess = [lastSilentRefreshAt, reading?.roomNo == targetRoom ? reading?.updatedAt : nil]
                .compactMap { $0 }
                .max()
            if let latest = latestSuccess, now.timeIntervalSince(latest) < minSilentInterval {
                return
            }
        }
        lastSilentRefreshAt = now
        await refresh(silent: true)
    }

    func refresh(silent: Bool = false) async {
        if queryMode == .publicQuery {
            await queryPublic(silent: silent)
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
    private func queryPublic(silent: Bool = false) async -> Bool {
        let room = roomNo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !room.isEmpty else {
            if !silent { errorMessage = "请先设置宿舍号（如 1-101）" }
            return false
        }
        let now = Date()
        if let until = quotaCooldownUntil, until > now {
            if !silent {
                let minutes = Int(until.timeIntervalSince(now) / 60) + 1
                errorMessage = "当前查询人数过多，请 \(minutes) 分钟后再试"
            }
            return false
        }
        guard !loading else { return false }
        let fresh = silent ? false : nextFresh(now)
        loading = true
        if !silent { errorMessage = nil }
        ElectricityWidgetStore.beginRefreshLease(for: room)
        defer {
            loading = false
            ElectricityWidgetStore.endRefreshLease()
        }
        do {
            let result = try await PublicElectricityClient.query(room: room, fresh: fresh, preferredBase: cachedPublicBase)
            cachedPublicBase = result.baseURL
            defaults.set(result.baseURL, forKey: keyPublicBase)
            publicEndpointReady = true
            lastSilentRefreshAt = Date()
            saveReading(result.reading)
            if !silent {
                defaults.set(Date().timeIntervalSince1970, forKey: keyLastManualSuccessAt)
            }
            return true
        } catch {
            if !silent || reading == nil {
                applyPublicError(error)
            } else if let publicError = error as? PublicQueryError, publicError.retryAfterSeconds > 0 {
                let until = Date().addingTimeInterval(TimeInterval(publicError.retryAfterSeconds))
                quotaCooldownUntil = until
                defaults.set(until, forKey: keyCooldownUntil)
            }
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

    /// 获取指定宿舍号的历史查询记录（按时间升序）
    func history(for room: String) -> [ElectricityHistoryPoint] {
        let key = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return [] }
        return (historyByRoom[key] ?? []).sorted { $0.recordedAt < $1.recordedAt }
    }

    func logout() {
        // 仅注销登录态与凭据，保留按宿舍号入库的电费历史查询记录
        deleteKeychain(account: "username")
        deleteKeychain(account: "password")
        defaults.removeObject(forKey: keyLastManualQueryAt)
        defaults.removeObject(forKey: keyLastManualSuccessAt)
        cachedSession = nil
        username = ""
        errorMessage = nil
        isLoggedIn = false
        syncToWidget(reload: true)
    }

    /// 吸收小组件后台 6 小时定时拉取到的电量记录，并入对应宿舍的历史折线图。
    func absorbWidgetRecords() {
        let pending = ElectricityWidgetStore.consumePendingRecords()
        guard !pending.isEmpty else { return }
        var changed = false
        for rec in pending {
            let key = rec.roomNo.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, rec.value.isFinite else { continue }
            var list = historyByRoom[key] ?? []
            let point = ElectricityHistoryPoint(value: rec.value, recordedAt: rec.recordedAt)
            if let last = list.last,
               abs(last.recordedAt.timeIntervalSince(point.recordedAt)) < 1,
               abs(last.value - point.value) < 0.0001 {
                continue
            }
            list.append(point)
            let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
            list = list.filter { $0.recordedAt >= cutoff }.sorted { $0.recordedAt < $1.recordedAt }
            if list.count > 200 { list = Array(list.suffix(200)) }
            historyByRoom[key] = list
            changed = true
            if key == roomNo, (reading == nil || rec.recordedAt > (reading?.updatedAt ?? .distantPast)) {
                let old = reading
                let prev = (old != nil && old?.roomNo == key) ? old : previousReading
                let newReading = ElectricityReading(
                    roomNo: key,
                    roomDisplayName: old?.roomDisplayName ?? "宿舍 \(key)",
                    unitTitle: "剩余电量",
                    remainingText: String(format: "%.2f度", rec.value),
                    updatedAt: rec.recordedAt,
                    value: rec.value
                )
                reading = newReading
                previousReading = prev
                if let data = try? JSONEncoder().encode(newReading) { defaults.set(data, forKey: keyReading) }
                if let prev, let data = try? JSONEncoder().encode(prev) { defaults.set(data, forKey: keyPreviousReading) }
            }
        }
        if changed { persistHistory() }
    }

    private func syncToWidget(reload: Bool) {
        let snap = ElectricityWidgetSnapshot(
            queryMode: queryMode.rawValue,
            roomNo: roomNo,
            remainingText: reading?.remainingText,
            value: reading?.numericValue,
            previousValue: (previousReading?.roomNo == reading?.roomNo) ? previousReading?.numericValue : nil,
            updatedAt: reading?.updatedAt,
            publicBaseURL: cachedPublicBase,
            quotaCooldownUntil: quotaCooldownUntil,
            errorMessage: nil
        )
        ElectricityWidgetStore.write(snap)
        if reload {
            WidgetCenter.shared.reloadTimelines(ofKind: "WtsElectricity")
        }
    }

    /// 写入一次成功查询的结果：旧的当前值降为「上一次」，并按宿舍号追加进历史记录。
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
        appendHistory(for: r)
        syncToWidget(reload: true)
    }

    private func appendHistory(for r: ElectricityReading) {
        let key = r.roomNo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, let val = r.numericValue, val.isFinite else { return }
        var list = historyByRoom[key] ?? []
        let point = ElectricityHistoryPoint(value: val, recordedAt: r.updatedAt)
        if let last = list.last,
           abs(last.recordedAt.timeIntervalSince(point.recordedAt)) < 1,
           abs(last.value - point.value) < 0.0001 {
            return
        }
        list.append(point)
        // 仅保留最近 30 天内最多 200 条，防止长期堆积
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        list = list.filter { $0.recordedAt >= cutoff }.sorted { $0.recordedAt < $1.recordedAt }
        if list.count > 200 {
            list = Array(list.suffix(200))
        }
        historyByRoom[key] = list
        persistHistory()
    }

    private func persistHistory() {
        if let data = try? JSONEncoder().encode(historyByRoom) {
            defaults.set(data, forKey: keyHistoryByRoom)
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
