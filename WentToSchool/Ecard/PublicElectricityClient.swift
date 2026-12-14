import Foundation

enum PublicEndpointState {
    case healthy
    case quotaLimited
    case unavailable
}

struct PublicEndpointProbe {
    let baseURL: String
    let state: PublicEndpointState
    let retryAfterMinutes: Int
}

struct PublicQueryError: LocalizedError {
    let message: String
    /// 端点本身不可用（可换端点重试）；400/404 这类参数问题不重试
    let endpointUnusable: Bool
    let retryAfterSeconds: Int

    var errorDescription: String? { message }

    init(message: String, endpointUnusable: Bool = false, retryAfterSeconds: Int = 0) {
        self.message = message
        self.endpointUnusable = endpointUnusable
        self.retryAfterSeconds = retryAfterSeconds
    }
}

struct PublicQueryResult {
    let reading: ElectricityReading
    let baseURL: String
    let cached: Bool
}

/// 免登录公共电费查询端点客户端。
///
/// 节点清单由网关 https://cxwg.ttan.xin/port 维护（接口地址不展示给用户），按顺序探测 /healthy 选出第一个可用端点。
/// 端点是全校共享的配额池：429 直接按返回的分钟数冷却，500/502 不自动重试，
/// 查询超时留给服务端完成它自己的重试（服务端最坏约 20 秒）。
enum PublicElectricityClient {
    static let portListURL = URL(string: "https://cxwg.ttan.xin/port")!
    static let noEndpointMessage = "当前无可用查询端点，请稍后再试"

    private actor EndpointListCache {
        private let ttl: TimeInterval = 15
        private var endpoints: [String] = []
        private var fetchedAt: Date?

        func get() -> [String]? {
            guard let fetchedAt, !endpoints.isEmpty, Date().timeIntervalSince(fetchedAt) < ttl else {
                return nil
            }
            return endpoints
        }

        func set(_ list: [String]) {
            endpoints = list
            fetchedAt = Date()
        }
    }

    private static let listCache = EndpointListCache()

    private static let listSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 12
        return URLSession(configuration: cfg)
    }()

    private static let probeSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 10
        return URLSession(configuration: cfg)
    }()

    private static let querySession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 40
        return URLSession(configuration: cfg)
    }()

    // MARK: - 端点列表

    /// 从网关拉取节点清单（支持 15 秒本地缓存，节点异常时可跳过缓存重取）
    static func fetchEndpoints(forceRefresh: Bool = false) async throws -> [String] {
        if !forceRefresh, let cached = await listCache.get() {
            return cached
        }
        var req = URLRequest(url: portListURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await listSession.data(for: req)
        } catch {
            throw PublicQueryError(message: "获取查询端点列表失败，请检查网络后重试")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw PublicQueryError(message: "获取查询端点列表失败（HTTP \(status)）")
        }
        let endpoints = parseEndpoints(data)
        guard !endpoints.isEmpty else {
            throw PublicQueryError(message: noEndpointMessage)
        }
        await listCache.set(endpoints)
        return endpoints
    }

    private static func parseEndpoints(_ data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var raw: [String] = []

        func collect(_ item: Any) {
            if let s = item as? String {
                raw.append(s)
            } else if let dict = item as? [String: Any] {
                for key in ["url", "host", "domain", "endpoint", "address", "base", "server", "port"] {
                    if let s = dict[key] as? String { raw.append(s) }
                }
            }
        }

        if let array = root as? [Any] {
            array.forEach(collect)
        } else if let dict = root as? [String: Any] {
            var matched = false
            for key in ["port", "ports", "endpoints", "servers", "list"] {
                guard let value = dict[key] else { continue }
                matched = true
                if let array = value as? [Any] {
                    array.forEach(collect)
                } else {
                    collect(value)
                }
            }
            if !matched { collect(dict) }
        } else {
            collect(root)
        }

        var seen = Set<String>()
        return raw.compactMap { normalizeBaseURL($0) }.filter { seen.insert($0).inserted }
    }

    private static func normalizeBaseURL(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty else { return nil }
        let withScheme: String
        if trimmed.hasPrefix("https://") {
            withScheme = trimmed
        } else if trimmed.hasPrefix("http://") {
            withScheme = "https://" + trimmed.dropFirst("http://".count)
        } else {
            withScheme = "https://" + trimmed
        }
        return withScheme.count > "https://".count ? withScheme : nil
    }

    // MARK: - 健康检查

    /// /healthy 只回答「能不能查」，不消耗配额
    static func probe(baseURL: String) async -> PublicEndpointProbe {
        guard let url = URL(string: baseURL + "/healthy") else {
            return PublicEndpointProbe(baseURL: baseURL, state: .unavailable, retryAfterMinutes: 0)
        }
        do {
            let (data, response) = try await probeSession.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let payload = obj?["data"] as? [String: Any]
            let limited = (payload?["limited"] as? Bool) ?? false
            let upstreamOK = payload?["upstream_ok"] as? Bool
            let minutes = (payload?["retry_after_minutes"] as? Int) ?? 0
            let state: PublicEndpointState
            if limited {
                state = .quotaLimited
            } else if (200..<300).contains(status), upstreamOK == true {
                state = .healthy
            } else {
                state = .unavailable
            }
            return PublicEndpointProbe(baseURL: baseURL, state: state, retryAfterMinutes: minutes)
        } catch {
            return PublicEndpointProbe(baseURL: baseURL, state: .unavailable, retryAfterMinutes: 0)
        }
    }

    /// 按顺序探测端点列表，返回第一个可用端点；全部因配额耗尽不可用时提示「查询人数过多」
    static func resolveEndpoint(excluding: Set<String> = []) async throws -> String {
        let endpoints = try await fetchEndpoints(forceRefresh: !excluding.isEmpty).filter { !excluding.contains($0) }
        guard !endpoints.isEmpty else {
            throw PublicQueryError(message: noEndpointMessage)
        }
        var quotaProbe: PublicEndpointProbe?
        for base in endpoints {
            let result = await probe(baseURL: base)
            switch result.state {
            case .healthy:
                return base
            case .quotaLimited:
                if quotaProbe == nil { quotaProbe = result }
            case .unavailable:
                break
            }
        }
        if let quotaProbe {
            let minutes = max(quotaProbe.retryAfterMinutes, 1)
            throw PublicQueryError(
                message: "当前查询人数过多，请 \(minutes) 分钟后再试",
                endpointUnusable: true,
                retryAfterSeconds: minutes * 60
            )
        }
        throw PublicQueryError(message: noEndpointMessage)
    }

    // MARK: - 查询

    /// 查询电量。preferredBase 不可用时自动重新拉端点列表并换端点重试一次。
    static func query(room: String, fresh: Bool, preferredBase: String?) async throws -> PublicQueryResult {
        let trimmed = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PublicQueryError(message: "请先设置宿舍号（如 1-101）")
        }

        var base: String
        if let preferredBase {
            base = preferredBase
        } else {
            base = try await resolveEndpoint()
        }
        var tried: Set<String> = [base]
        var retried = false
        while true {
            do {
                return try await post(baseURL: base, room: trimmed, fresh: fresh)
            } catch let error as PublicQueryError {
                guard error.endpointUnusable, !retried else { throw error }
                retried = true
                do {
                    base = try await resolveEndpoint(excluding: tried)
                } catch let resolveError as PublicQueryError {
                    // 没有别的端点可换：配额耗尽保留原提示，其余按「无可用端点」处理
                    if error.retryAfterSeconds > 0 { throw error }
                    throw PublicQueryError(message: resolveError.message, retryAfterSeconds: resolveError.retryAfterSeconds)
                }
                tried.insert(base)
            }
        }
    }

    private static func post(baseURL: String, room: String, fresh: Bool) async throws -> PublicQueryResult {
        guard let url = URL(string: baseURL + "/chaxun") else {
            throw PublicQueryError(message: "查询端点地址无效", endpointUnusable: true)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["room": room, "fresh": fresh])

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await querySession.data(for: req)
        } catch {
            throw PublicQueryError(message: "网络异常，请检查网络后重试", endpointUnusable: true)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = (obj?["code"] as? Int) ?? status
        let msg = ((obj?["msg"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = obj?["data"] as? [String: Any]

        if (200..<300).contains(status), code == 0, let payload {
            return PublicQueryResult(
                reading: makeReading(room: room, payload: payload),
                baseURL: baseURL,
                cached: (payload["cached"] as? Bool) ?? false
            )
        }

        switch code {
        case 400:
            throw PublicQueryError(message: "宿舍号格式有误，请检查栋号-房号（如 1-101）")
        case 404:
            throw PublicQueryError(message: "未找到该宿舍，请检查栋号-房号（如 1-101）")
        case 429:
            let seconds = (payload?["retry_after_seconds"] as? Int)
                ?? ((payload?["retry_after_minutes"] as? Int) ?? 0) * 60
            let detail = msg.isEmpty ? "请稍后再试" : msg
            throw PublicQueryError(
                message: "当前查询人数过多，\(detail)",
                endpointUnusable: true,
                retryAfterSeconds: seconds
            )
        case 500:
            throw PublicQueryError(message: "查询服务暂时异常，请稍后重试", endpointUnusable: true)
        case 502, 503:
            throw PublicQueryError(message: "学校系统暂时不可用，请稍后重试", endpointUnusable: true)
        default:
            throw PublicQueryError(message: "查询失败（HTTP \(status)）", endpointUnusable: true)
        }
    }

    private static func makeReading(room: String, payload: [String: Any]) -> ElectricityReading {
        let value = payload["value"] as? Double
        let unit = ((payload["unit"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedUnit = unit.isEmpty ? "度" : unit
        var remaining = ((payload["remaining"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if remaining.isEmpty {
            remaining = value.map { "\($0)\(resolvedUnit)" } ?? "--"
        }
        let name = ((payload["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let unitTitle = ((payload["unit_title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return ElectricityReading(
            roomNo: room,
            roomDisplayName: name.isEmpty ? room : name,
            unitTitle: unitTitle.isEmpty ? "剩余电量" : unitTitle,
            remainingText: remaining,
            updatedAt: parseQueriedAt(payload["queried_at"] as? String) ?? Date(),
            value: value
        )
    }

    private static func parseQueriedAt(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: raw)
    }
}
