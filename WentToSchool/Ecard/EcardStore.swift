import Foundation
import Security

/// 缴费一卡通状态与本地持久化（凭据存 iOS Keychain，宿舍号与最近电量读数存 UserDefaults）。
@MainActor
final class EcardStore: ObservableObject {
    static let shared = EcardStore()

    @Published private(set) var isLoggedIn: Bool = false
    @Published private(set) var username: String = ""
    @Published private(set) var roomNo: String = ""
    @Published private(set) var reading: ElectricityReading?
    @Published private(set) var loading: Bool = false
    @Published private(set) var errorMessage: String?

    private var cachedSession: EcardSession?
    private var lastSilentRefreshAt: Date?
    private let minSilentInterval: TimeInterval = 15 * 60

    private let defaults = UserDefaults.standard
    private let keychainService = "com.hualala.wenttoschool.ecard"
    private let keyRoom = "wts_ecard_room"
    private let keyReading = "wts_ecard_reading_v1"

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
        roomNo = trimmed
        defaults.set(trimmed, forKey: keyRoom)
        await refresh()
    }

    func refreshSilentlyIfNeeded(force: Bool = false) async {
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

    func logout() {
        deleteKeychain(account: "username")
        deleteKeychain(account: "password")
        defaults.removeObject(forKey: keyRoom)
        defaults.removeObject(forKey: keyReading)
        cachedSession = nil
        username = ""
        roomNo = ""
        reading = nil
        errorMessage = nil
        isLoggedIn = false
    }

    private func saveReading(_ r: ElectricityReading) {
        reading = r
        errorMessage = nil
        if let data = try? JSONEncoder().encode(r) {
            defaults.set(data, forKey: keyReading)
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
