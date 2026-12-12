import Foundation

/// 前台静默检测 GitHub Releases 新版本：
/// - 检测到新版本时仅弹窗提示一次（不强制更新、不自动下载），关闭后注销弹窗未读状态；
/// - 只要当前版本仍低于最新版本，就在「我的」Tab 与「版本」入口持续保留小红点提示。
@MainActor
final class AppUpdateMonitor: ObservableObject {
    static let shared = AppUpdateMonitor()

    @Published private(set) var availableVersion: String?
    @Published private(set) var availableReleaseURL: URL?
    @Published private(set) var availableReleaseNotes: String?
    @Published var showUpdatePopup = false

    var hasUpdate: Bool { availableVersion != nil }

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.4.0"
    }

    private let defaults = UserDefaults.standard
    private let keyPromptedVersion = "wts_update_prompted_version"
    private let keyCachedVersion = "wts_update_cached_version"
    private let keyCachedURL = "wts_update_cached_url"
    private let keyCachedNotes = "wts_update_cached_notes"
    private let minSilentInterval: TimeInterval = 15 * 60

    private var lastCheckAt: Date?
    private var checking = false

    private struct GitHubRelease: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
    }

    private init() {
        hydrateCachedState()
    }

    func hydrateCachedState() {
        if let cached = defaults.string(forKey: keyCachedVersion)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cached.isEmpty,
           Self.isVersion(cached, newerThan: currentVersion) {
            availableVersion = cached
            if let urlStr = defaults.string(forKey: keyCachedURL) {
                availableReleaseURL = URL(string: urlStr)
            }
            availableReleaseNotes = defaults.string(forKey: keyCachedNotes)
        } else {
            clearCachedUpdate()
        }
    }

    func checkSilentlyIfNeeded(force: Bool = false) async {
        hydrateCachedState()
        guard !checking else { return }
        if !force, let last = lastCheckAt, Date().timeIntervalSince(last) < minSilentInterval {
            return
        }
        checking = true
        lastCheckAt = Date()
        defer { checking = false }

        do {
            let result = try await fetchLatestRelease()
            applyRelease(latest: result.latest, htmlURL: result.htmlURL, notes: result.notes, allowPopup: true)
        } catch {
            // 静默轮询失败不打扰用户
        }
    }

    /// 每次进入「版本」页时调用：跳过节流强制刷新一次，只更新页面数据，不弹新版本弹窗
    func refreshForVersionPage() async {
        hydrateCachedState()
        guard !checking else { return }
        checking = true
        lastCheckAt = Date()
        defer { checking = false }

        do {
            let result = try await fetchLatestRelease()
            applyRelease(latest: result.latest, htmlURL: result.htmlURL, notes: result.notes, allowPopup: false)
        } catch {
            // 刷新失败时保留缓存的版本信息，页面仍可手动检测
        }
    }

    func checkManually() async throws -> (latest: String, isNewer: Bool, htmlURL: URL?) {
        let result = try await fetchLatestRelease()
        let newer = Self.isVersion(result.latest, newerThan: currentVersion)
        applyRelease(latest: result.latest, htmlURL: result.htmlURL, notes: result.notes, allowPopup: false)
        return (result.latest, newer, result.htmlURL)
    }

    func markPopupRead() {
        if let ver = availableVersion {
            defaults.set(ver, forKey: keyPromptedVersion)
        }
        showUpdatePopup = false
    }

    private func applyRelease(latest: String, htmlURL: URL?, notes: String?, allowPopup: Bool) {
        if Self.isVersion(latest, newerThan: currentVersion) {
            availableVersion = latest
            availableReleaseURL = htmlURL
            availableReleaseNotes = notes
            defaults.set(latest, forKey: keyCachedVersion)
            defaults.set(htmlURL?.absoluteString, forKey: keyCachedURL)
            defaults.set(notes, forKey: keyCachedNotes)

            let prompted = defaults.string(forKey: keyPromptedVersion)
            if allowPopup && prompted != latest {
                showUpdatePopup = true
            }
        } else {
            clearCachedUpdate()
        }
    }

    private func clearCachedUpdate() {
        availableVersion = nil
        availableReleaseURL = nil
        availableReleaseNotes = nil
        showUpdatePopup = false
        defaults.removeObject(forKey: keyCachedVersion)
        defaults.removeObject(forKey: keyCachedURL)
        defaults.removeObject(forKey: keyCachedNotes)
    }

    private func fetchLatestRelease() async throws -> (latest: String, htmlURL: URL?, notes: String?) {
        guard let url = URL(string: "https://api.github.com/repos/TTanDev/went-to-school-ios/releases/latest") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw URLError(.badServerResponse)
        }
        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        return (latest, URL(string: release.html_url), release.body)
    }

    static func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
        let a = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va != vb { return va > vb }
        }
        return false
    }
}
