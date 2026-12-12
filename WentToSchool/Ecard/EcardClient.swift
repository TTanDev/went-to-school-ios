import Foundation
import CryptoKit

/// 广西制造工程职业技术学院 · 缴费一卡通电费查询纯代码客户端（仅包含只读查询接口，不涉及支付/下单）。
/// 完整复现：SSO SM2 登录 → 302 取 code → ssoRedirect 换 SESSION → firstInterFace → getUserBaseInfo → typeList → merMapList → selectAndCheckOrder。
struct EcardSession: Sendable {
    let sessionToken: String
    let merchantId: Int
    let userInfoId: Int
    let rechMerMapId: Int
    let cookies: [String: [String: String]]
}

struct ElectricityReading: Codable, Equatable, Sendable {
    let roomNo: String
    let roomDisplayName: String
    let unitTitle: String
    let remainingText: String
    let updatedAt: Date
    let value: Double?

    init(
        roomNo: String,
        roomDisplayName: String,
        unitTitle: String,
        remainingText: String,
        updatedAt: Date,
        value: Double? = nil
    ) {
        self.roomNo = roomNo
        self.roomDisplayName = roomDisplayName
        self.unitTitle = unitTitle
        self.remainingText = remainingText
        self.updatedAt = updatedAt
        self.value = value
    }

    /// 数值优先用接口给的值；登录查询只有「62.81度」这类文本时从文本里解析
    var numericValue: Double? {
        if let value { return value }
        guard let range = remainingText.range(of: "-?\\d+(?:\\.\\d+)?", options: .regularExpression) else {
            return nil
        }
        return Double(remainingText[range])
    }
}

enum EcardError: LocalizedError {
    case cryptoFailed
    case loginFailed(String)
    case sessionExpired
    case roomNotFound(String)
    case apiFailed(String)

    var errorDescription: String? {
        switch self {
        case .cryptoFailed: return "凭据加密失败，请重试"
        case .loginFailed(let m): return m
        case .sessionExpired: return "一卡通会话已失效"
        case .roomNotFound(let room): return "未查询到宿舍「\(room)」的电量信息，请检查宿舍号格式（如 1-101）"
        case .apiFailed(let m): return m
        }
    }
}

final class EcardClient {
    static let domain = "gxzzgczyjsxy.mp.sinojy.cn"
    static let ssoHost = "sso.mp.sinojy.cn"
    static let resetPasswordURL = URL(string: "https://gxzzgczyjsxy.mp.sinojy.cn/SL240000")!

    private static let sm2PublicKey =
        "04" +
        "91acf8c37019924eddbeec22867476532f21e3d252e6f2fc422af681dcaffd80" +
        "52bacfe58e0477d293ae78aa5f7b62bb1feaa4cf55f56408e775e7011862b274"
    private static let tokenSalt = "hgf434h767s3r56f"
    private static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private let urlSession: URLSession
    private var jar: [String: [String: String]] = [:]

    init(initialCookies: [String: [String: String]] = [:]) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 30
        self.urlSession = URLSession(configuration: cfg, delegate: NoRedirectDelegate(), delegateQueue: nil)
        self.jar = initialCookies
    }

    // MARK: - 签名与工具

    static func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func signToken(bodyStr: String, rand: String) -> String {
        let suffix = String(rand.suffix(6))
        return md5Hex(tokenSalt + md5Hex(suffix + md5Hex(bodyStr)))
    }

    private static func rand13() -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<13).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }

    private static func requestId() -> String {
        let ms = String(Int64(Date().timeIntervalSince1970 * 1000))
        let tail = String(ms.suffix(5))
        let r5 = String(format: "%05d", Int.random(in: 0..<100000))
        return "403" + tail + r5
    }

    private static func escapeJsonString(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "\\": out.append("\\\\")
            case "\"": out.append("\\\"")
            case "\n": out.append("\\n")
            case "\r": out.append("\\r")
            case "\t": out.append("\\t")
            default: out.append(ch)
            }
        }
        return out
    }

    private func cookieHeader(for host: String) -> String {
        guard let map = jar[host], !map.isEmpty else { return "" }
        return map.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    private func storeCookies(host: String, response: HTTPURLResponse) {
        guard let url = response.url else { return }
        var fields: [String: String] = [:]
        for (k, v) in response.allHeaderFields {
            if let ks = k as? String, let vs = v as? String {
                fields[ks] = vs
            }
        }
        let parsed = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        if !parsed.isEmpty {
            var bucket = jar[host] ?? [:]
            for c in parsed {
                bucket[c.name] = c.value
            }
            jar[host] = bucket
        }
    }

    private func request(
        host: String,
        path: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: String? = nil
    ) async throws -> (status: Int, location: String?, body: String) {
        guard let url = URL(string: "https://\(host)\(path)") else {
            throw EcardError.apiFailed("无效请求地址")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let cookie = cookieHeader(for: host)
        if !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let body {
            req.httpBody = Data(body.utf8)
        }

        let (data, resp) = try await urlSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw EcardError.apiFailed("服务端无响应")
        }
        storeCookies(host: host, response: http)
        let loc = http.value(forHTTPHeaderField: "Location")
        let text = String(data: data, encoding: .utf8) ?? ""
        return (http.statusCode, loc, text)
    }

    private func api(
        path: String,
        bodyStr: String? = nil,
        sessionToken: String? = nil
    ) async throws -> (status: Int, dict: [String: Any], raw: String) {
        let rand = Self.rand13()
        var headers: [String: String] = [
            "requestsitedomain": Self.domain,
            "requestid": Self.requestId(),
            "rand": rand,
            "token": bodyStr.map { Self.signToken(bodyStr: $0, rand: rand) } ?? "",
            "sessiontoken": sessionToken ?? ""
        ]
        if bodyStr != nil {
            headers["Content-Type"] = "application/json"
        }
        let res = try await request(
            host: Self.domain,
            path: "/api" + path,
            method: bodyStr == nil ? "GET" : "POST",
            headers: headers,
            body: bodyStr
        )
        let dict = (try? JSONSerialization.jsonObject(with: Data(res.body.utf8))) as? [String: Any] ?? [:]
        return (res.status, dict, res.body)
    }

    private static func urlEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    // MARK: - 1. 登录并初始化电费业务上下文

    func loginAndPrepare(username: String, password: String) async throws -> EcardSession {
        let ts = Int64(Date().timeIntervalSince1970 * 1000)
        let userB64 = Data("\(username)|\(ts)".utf8).base64EncodedString()
        let pwdB64 = Data("\(password)|\(ts)".utf8).base64EncodedString()

        guard let encUser = SM2Crypto.encryptHex(plain: Data(userB64.utf8), publicKeyHex: Self.sm2PublicKey),
              let encPwd = SM2Crypto.encryptHex(plain: Data(pwdB64.utf8), publicKeyHex: Self.sm2PublicKey) else {
            throw EcardError.cryptoFailed
        }

        // [1] POST /oauth2.0/loginSubmit
        let loginBody = "{\"userName\":\"\(encUser)\",\"pwd\":\"\(encPwd)\",\"service\":\"https://\(Self.domain)\"}"
        let r1 = try await request(
            host: Self.ssoHost,
            path: "/oauth2.0/loginSubmit",
            method: "POST",
            headers: [
                "Content-Type": "application/json",
                "Referer": "https://\(Self.domain)/"
            ],
            body: loginBody
        )
        let r1Dict = (try? JSONSerialization.jsonObject(with: Data(r1.body.utf8))) as? [String: Any] ?? [:]
        if let code = r1Dict["code"] as? String, code != "00000000", code != "0" {
            let msg = (r1Dict["message"] as? String) ?? (r1Dict["msg"] as? String) ?? "学号或密码错误（\(code)）"
            throw EcardError.loginFailed(msg)
        }

        // [2] GET /oauth2.0/authorize (不跟随 302，提取 code)
        let serviceEncoded = Self.urlEncode("https://\(Self.domain)?ssoType=true")
        let redirectUri = "https://\(Self.domain):443/api/user/ssoRedirect.do?service=\(serviceEncoded)"
        let q = "redirect_uri=\(Self.urlEncode(redirectUri))&redirect_uri_domain=\(Self.domain)&h5LoginUri=SL200000"
        let r2 = try await request(
            host: Self.ssoHost,
            path: "/oauth2.0/authorize?" + q,
            headers: ["Referer": "https://\(Self.domain)/"]
        )
        guard r2.status == 302,
              let loc2 = r2.location,
              let comp2 = URLComponents(string: loc2),
              let code = comp2.queryItems?.first(where: { $0.name == "code" })?.value,
              !code.isEmpty else {
            throw EcardError.loginFailed("登录未通过，请检查学号或一卡通密码")
        }

        // [3] GET /api/user/ssoRedirect.do?service=...&code=...
        let r3 = try await request(
            host: Self.domain,
            path: "/api/user/ssoRedirect.do?service=\(serviceEncoded)&code=\(Self.urlEncode(code))",
            headers: ["Referer": "https://\(Self.domain)/"]
        )
        guard r3.status == 302,
              let loc3 = r3.location,
              let comp3 = URLComponents(string: loc3) else {
            throw EcardError.loginFailed("一卡通会话建立失败")
        }
        let urlData = comp3.percentEncodedQuery ?? ""

        // [4] POST /api/pageService/firstInterFace (严格手拼 JSON 保证 key 顺序)
        let fiBody = "{\"domain\":\"\(Self.domain)\",\"isPayReturn\":null,\"merSwicthKeyArray\":[\"payment_others\",\"student_loan_remind\"],\"ssoType\":\"true\",\"url_data\":\"\(Self.escapeJsonString(urlData))\"}"
        let fi = try await api(path: "/pageService/firstInterFace", bodyStr: fiBody)
        guard let sessionToken = fi.dict["sessionToken"] as? String, !sessionToken.isEmpty,
              let merchantId = Self.intValue(fi.dict["current_merchant_id"]) else {
            throw EcardError.apiFailed("获取一卡通会话令牌失败")
        }

        // [5] GET /api/user/getUserBaseInfo
        let ub = try await api(path: "/user/getUserBaseInfo", bodyStr: nil, sessionToken: sessionToken)
        let userInfoId = Self.intValue(ub.dict["userInfoId"])
            ?? Self.intValue((ub.dict["data_json"] as? [String: Any])?["userInfoId"])
            ?? Self.intValue((ub.dict["datajson"] as? [String: Any])?["userInfoId"])
        guard let uid = userInfoId else {
            throw EcardError.apiFailed("获取用户信息失败")
        }

        // [6] POST /api/rechargeMobileService/typeList
        let tlBody = "{\"merchantId\":\(merchantId),\"userInfoId\":\(uid)}"
        let tl = try await api(path: "/rechargeMobileService/typeList", bodyStr: tlBody, sessionToken: sessionToken)
        guard let types = (tl.dict["datajson"] as? [[String: Any]]) ?? (tl.dict["data_json"] as? [[String: Any]]),
              !types.isEmpty else {
            throw EcardError.apiFailed("获取充值业务类型失败")
        }
        let elecType = types.first(where: { ($0["rechTypeName"] as? String) == "电费充值" }) ?? types[0]
        guard let rechTypeId = Self.intValue(elecType["id"]) else {
            throw EcardError.apiFailed("未找到电费查询入口")
        }

        // [7] POST /api/rechargeMobileService/merMapList
        let mlBody = "{\"merchantId\":\(merchantId),\"rechTypeId\":\(rechTypeId)}"
        let ml = try await api(path: "/rechargeMobileService/merMapList", bodyStr: mlBody, sessionToken: sessionToken)
        guard let groups = (ml.dict["datajson"] as? [String: Any]) ?? (ml.dict["data_json"] as? [String: Any]),
              let firstKey = groups.keys.sorted().first,
              let arr = groups[firstKey] as? [[String: Any]],
              let firstItem = arr.first,
              let billMobile = firstItem["rechBillMobile"] as? [String: Any],
              let rechMerMapId = Self.intValue(billMobile["id"]) else {
            throw EcardError.apiFailed("获取电费商户配置失败")
        }

        return EcardSession(
            sessionToken: sessionToken,
            merchantId: merchantId,
            userInfoId: uid,
            rechMerMapId: rechMerMapId,
            cookies: jar
        )
    }

    // MARK: - 2. 只读查询宿舍剩余电量

    func queryElectricity(session: EcardSession, room: String) async throws -> ElectricityReading {
        let trimmed = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw EcardError.roomNotFound(trimmed)
        }
        // [8] POST /api/rechargeMobileService/selectAndCheckOrder（纯查询，严格按前端 key 顺序手拼 JSON）
        let body = "{\"merchantId\":\(session.merchantId),\"userInfoId\":\(session.userInfoId),\"rechMerMapId\":\(session.rechMerMapId),\"custRechNo\":\"\(Self.escapeJsonString(trimmed))\"}"
        let res = try await api(
            path: "/rechargeMobileService/selectAndCheckOrder",
            bodyStr: body,
            sessionToken: session.sessionToken
        )

        let code = res.dict["code"] as? String ?? ""
        let dataObj = (res.dict["datajson"] as? [String: Any]) ?? (res.dict["data_json"] as? [String: Any])
        let deviceList = dataObj?["deviceInfo"] as? [[String: Any]]
        if let first = deviceList?.first,
           let unitValue = first["unitValue"] as? String,
           !unitValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let nameValue = (first["nameValue"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let unitTitle = (first["unitTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "剩余电量"
            let displayName = !nameValue.isEmpty ? nameValue : trimmed
            return ElectricityReading(
                roomNo: trimmed,
                roomDisplayName: displayName,
                unitTitle: unitTitle.isEmpty ? "剩余电量" : unitTitle,
                remainingText: unitValue.trimmingCharacters(in: .whitespacesAndNewlines),
                updatedAt: Date()
            )
        }

        if code == "E99999" {
            throw EcardError.roomNotFound(trimmed)
        }
        if res.status == 401 || code.lowercased().contains("session") || code.lowercased().contains("login") {
            throw EcardError.sessionExpired
        }
        let msg = (res.dict["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let msg, !msg.isEmpty {
            if msg.contains("登录") || msg.contains("会话") || msg.contains("超时") {
                throw EcardError.sessionExpired
            }
            throw EcardError.apiFailed(msg)
        }
        throw EcardError.roomNotFound(trimmed)
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }
}
