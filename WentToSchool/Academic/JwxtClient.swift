import Foundation
import CryptoKit

struct JwxtResult {
    let studentNo: String
    let studentName: String
    let className: String
    let term: String
    let xn: String
    let xq: String
    let slots: [ClassSlot]
    let enrollmentDate: String?
    let gender: String?
    let birthday: String?
}

enum JwxtError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

/// 青果教务客户端：同一会话同时支撑课表与学业成绩抓取，避免重复登录。
final class JwxtClient {
    static let baseURL = "https://jwxt.gxzzzy.cn"

    private let session: URLSession
    private var loggedInUsername: String?

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 60
        session = URLSession(configuration: config)
    }

    private var hasJwxtCookies: Bool {
        guard let url = URL(string: Self.baseURL) else { return false }
        return !(HTTPCookieStorage.shared.cookies(for: url) ?? []).isEmpty
    }

    func resetSession() {
        loggedInUsername = nil
        if let url = URL(string: Self.baseURL),
           let cookies = HTTPCookieStorage.shared.cookies(for: url) {
            cookies.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        }
    }

    /// 认证登录并建立 Cookie 会话
    func login(username: String, password: String) async throws {
        resetSession()
        let sid = try await openLoginPage()
        let desKey = try await text("/frame/homepage?method=getTempDeskey")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !desKey.isEmpty else {
            throw JwxtError.message("教务系统未返回加密密钥，可能已改版")
        }
        let timestamp = try await text("/frame/homepage?method=getTempNowtime")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let rand = ""
        let encPassword = md5Hex(md5Hex(password) + md5Hex(rand))
        let encUser = Data("\(username);;\(sid)".utf8).base64EncodedString()

        let rawParams = "_u\(rand)=\(encUser)"
            + "&_p\(rand)=\(encPassword)"
            + "&randnumber=\(rand)"
            + "&isPasswordPolicy=1"
            + "&txt_mm_expression=&txt_mm_length=&txt_mm_userzh="
            + "&hid_flag=1&hidlag=1&hid_dxyzm="

        let encParams = Data(KingoDES.encrypt(rawParams, key: desKey).utf8)
            .base64EncodedString()
        let token = md5Hex(md5Hex(rawParams) + md5Hex(timestamp))

        var body = "params=\(encParams.urlEncoded())"
        body += "&token=\(token)"
        body += "&timestamp=\(timestamp.urlEncoded())"
        body += "&deskey=&ssessionid=\(sid)"

        let loginData = try await send("POST", "/cas/logon.action", body: body,
                                       referer: "\(Self.baseURL)/cas/login.action", xhr: true)
        guard let json = try? JSONSerialization.jsonObject(with: loginData) as? [String: Any] else {
            throw JwxtError.message("登录返回格式异常")
        }
        guard "\(json["status"] ?? "")" == "200" else {
            throw JwxtError.message((json["message"] as? String) ?? "账号或密码错误")
        }
        loggedInUsername = username
    }

    private func ensureLoggedIn(username: String, password: String) async throws {
        if loggedInUsername != username || !hasJwxtCookies {
            try await login(username: username, password: password)
        }
    }

    /// 抓取整学期课表（复用会话；会话失效自动重登一次）
    func fetch(username: String, password: String) async throws -> JwxtResult {
        try await ensureLoggedIn(username: username, password: password)
        do {
            return try await fetchTimetableWithActiveSession(username: username)
        } catch {
            // 会话可能已过期，重登一次再试
            try await login(username: username, password: password)
            return try await fetchTimetableWithActiveSession(username: username)
        }
    }

    private func fetchTimetableWithActiveSession(username: String) async throws -> JwxtResult {
        let main = try await text("/frame/home/js/SetMainInfo.jsp")
        let userCode = pick("G_USER_CODE", in: main) ?? ""
        let xn = pick("_currentXn", in: main) ?? ""
        let xq = pick("_currentXq", in: main) ?? "0"
        guard !userCode.isEmpty else { throw JwxtError.message("登录态失效，请重试") }

        let params = "xn=\(xn)&xq=\(xq)&xh=\(userCode)"
        let encoded = Data(params.utf8).base64EncodedString().urlEncoded()
        let gridData = try await send(
            "GET", "/student/wsxk.xskcb10319.jsp?params=\(encoded)",
            referer: "\(Self.baseURL)/student/xkjg.wdkb.jsp")

        let parsed = JwxtParser.parse(JwxtGradesParser.decodeHTML(gridData))
        guard !parsed.courses.isEmpty else {
            throw JwxtError.message("该学期没有查询到课程")
        }

        let slots = parsed.courses.map { c in
            ClassSlot(name: c.name, teacher: c.teacher, room: c.room, day: c.day,
                      startPeriod: c.startPeriod, endPeriod: c.endPeriod, weeks: c.weeks)
        }

        let baseInfo = await fetchStudentBaseInfoWithActiveSession()

        return JwxtResult(
            studentNo: parsed.studentNo ?? username,
            studentName: parsed.studentName ?? "",
            className: parsed.className ?? "",
            term: pick("_xnxqDesc", in: main) ?? "",
            xn: xn, xq: xq, slots: slots,
            enrollmentDate: baseInfo.enrollmentDate,
            gender: baseInfo.gender,
            birthday: baseInfo.birthday
        )
    }

    // MARK: - 历史课表（学期列表复用考试学期下拉 + 指定学期课表接口）

    /// 获取教务可检索的学期列表（按学期码倒序）
    func fetchHistoryTerms(username: String, password: String) async throws -> [JwxtDropOption] {
        try await ensureLoggedIn(username: username, password: password)
        do {
            return try await fetchHistoryTermOptionsWithActiveSession()
        } catch JwxtExamsParser.ParseError.invalidSession {
            try await login(username: username, password: password)
            return try await fetchHistoryTermOptionsWithActiveSession()
        }
    }

    private func fetchHistoryTermOptionsWithActiveSession() async throws -> [JwxtDropOption] {
        let data = try await send(
            "POST",
            "/frame/droplist/getDropLists.action",
            body: "comboBoxName=Ms_COMMON_FBXNXQ&paramValue=xtdm%3Djw%26zxtdm%3D7%26kgmc%3Dkw_fbksap",
            referer: "\(Self.baseURL)/",
            xhr: true
        )
        return try decodeDropList(data).sorted { $0.code > $1.code }
    }

    /// 抓取指定历史学期的课表（只读，不写当前课表与小组件）
    func fetchHistoryTimetable(
        username: String,
        password: String,
        termCode: String,
        termName: String
    ) async throws -> HistoryTimetable {
        try await ensureLoggedIn(username: username, password: password)
        do {
            return try await fetchHistoryTimetableWithActiveSession(
                termCode: termCode,
                termName: termName
            )
        } catch let error as JwxtError {
            if case .message(let message) = error,
               message.contains("没有查询到课程") || message.contains("学期编码格式异常") {
                throw error
            }
            try await login(username: username, password: password)
            return try await fetchHistoryTimetableWithActiveSession(
                termCode: termCode,
                termName: termName
            )
        } catch {
            try await login(username: username, password: password)
            return try await fetchHistoryTimetableWithActiveSession(
                termCode: termCode,
                termName: termName
            )
        }
    }

    private func fetchHistoryTimetableWithActiveSession(
        termCode: String,
        termName: String
    ) async throws -> HistoryTimetable {
        let main = try await text("/frame/home/js/SetMainInfo.jsp")
        let userCode = pick("G_USER_CODE", in: main) ?? ""
        guard !userCode.isEmpty else { throw JwxtError.message("登录态失效，请重试") }

        let xn = String(termCode.prefix(4))
        let xq = String(termCode.dropFirst(4))
        guard xn.count == 4, !xq.isEmpty else {
            throw JwxtError.message("学期编码格式异常：\(termCode)")
        }

        let params = "xn=\(xn)&xq=\(xq)&xh=\(userCode)"
        let encoded = Data(params.utf8).base64EncodedString().urlEncoded()
        let gridData = try await send(
            "GET", "/student/wsxk.xskcb10319.jsp?params=\(encoded)",
            referer: "\(Self.baseURL)/student/xkjg.wdkb.jsp"
        )
        let parsed = JwxtParser.parse(JwxtGradesParser.decodeHTML(gridData))
        guard !parsed.courses.isEmpty else {
            throw JwxtError.message("该学期没有查询到课程")
        }
        let slots = parsed.courses.map { c in
            ClassSlot(name: c.name, teacher: c.teacher, room: c.room, day: c.day,
                      startPeriod: c.startPeriod, endPeriod: c.endPeriod, weeks: c.weeks)
        }
        return HistoryTimetable(
            termCode: termCode,
            termName: termName,
            xn: xn,
            xq: xq,
            slots: slots,
            updatedAt: Date()
        )
    }

    /// 复用当前教务 Cookie 拉取学籍基本信息（入学时间 / 性别 / 出生日期），异常时静默兜底不影响课表同步
    private func fetchStudentBaseInfoWithActiveSession() async -> (enrollmentDate: String?, gender: String?, birthday: String?) {
        do {
            let data = try await send(
                "POST",
                "/STU_BaseInfoAction.do?hidOption=InitData&menucode_current=",
                body: nil,
                referer: "\(Self.baseURL)/student/stu.xsxj.xjda.jbxx.html",
                xhr: true
            )
            let xml = JwxtGradesParser.decodeHTML(data)
            let bd = capture(#"<bdtime>([^<]*)</bdtime>"#, xml)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let xb = capture(#"<xb>([^<]*)</xb>"#, xml)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let csrq = capture(#"<csrq>([^<]*)</csrq>"#, xml)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                bd?.isEmpty == false ? bd : nil,
                xb?.isEmpty == false ? xb : nil,
                csrq?.isEmpty == false ? csrq : nil
            )
        } catch {
            AppLog.shared.w("学籍基本信息拉取跳过", error.localizedDescription)
            return (nil, nil, nil)
        }
    }

    /// 抓取入学以来全部学业成绩（复用会话；会话失效自动重登一次）
    func fetchGrades(username: String, password: String) async throws -> AcademicGrades {
        try await ensureLoggedIn(username: username, password: password)
        do {
            return try await fetchGradesWithActiveSession()
        } catch JwxtGradesParser.ParseError.invalidSession {
            try await login(username: username, password: password)
            return try await fetchGradesWithActiveSession()
        }
    }

    private func fetchGradesWithActiveSession() async throws -> AcademicGrades {
        let data = try await send(
            "POST",
            "/student/xscj.stuckcj_data.jsp",
            body: "sjxz=sjxz1&ysyx=yxcj&zx=1&fx=0&wz=0",
            referer: "\(Self.baseURL)/"
        )
        let html = JwxtGradesParser.decodeHTML(data)
        do {
            return try JwxtGradesParser.parse(html)
        } catch let error as JwxtGradesParser.ParseError {
            if case let .parseFailed(snippet) = error {
                AppLog.shared.e("学业成绩解析失败", snippet)
            }
            throw error
        }
    }

    // MARK: - 考试安排（三级联动：学期列表 -> 考试轮次 -> ksapb_date.jsp）

    /// 抓取指定学期（未指定时自动取最新已发布学期）的全部轮次考试安排。
    func fetchExams(
        username: String,
        password: String,
        termCode: String? = nil
    ) async throws -> (availableTerms: [JwxtDropOption], term: ExamTerm?) {
        try await ensureLoggedIn(username: username, password: password)
        do {
            return try await fetchExamsWithActiveSession(termCode: termCode)
        } catch JwxtExamsParser.ParseError.invalidSession {
            try await login(username: username, password: password)
            return try await fetchExamsWithActiveSession(termCode: termCode)
        }
    }

    private func fetchExamsWithActiveSession(
        termCode: String?
    ) async throws -> (availableTerms: [JwxtDropOption], term: ExamTerm?) {
        let termsData = try await send(
            "POST",
            "/frame/droplist/getDropLists.action",
            body: "comboBoxName=Ms_COMMON_FBXNXQ&paramValue=xtdm%3Djw%26zxtdm%3D7%26kgmc%3Dkw_fbksap",
            referer: "\(Self.baseURL)/",
            xhr: true
        )
        let availableTerms = try decodeDropList(termsData).sorted { $0.code > $1.code }
        guard !availableTerms.isEmpty else {
            return ([], nil)
        }

        let target = termCode.flatMap { code in
            availableTerms.first { $0.code == code }
        } ?? availableTerms[0]

        let roundsData = try await send(
            "POST",
            "/frame/droplist/getDropLists.action",
            body: "comboBoxName=Ms_KSSW_FBKSLC&paramValue=xtdm%3Djw%26zxtdm%3D7%26kgmc%3Dkw_fbksap%26xnxq%3D\(target.code.urlEncoded())",
            referer: "\(Self.baseURL)/",
            xhr: true
        )
        let roundOptions = try decodeDropList(roundsData)
        guard !roundOptions.isEmpty else {
            return (availableTerms, ExamTerm(xnxq: target.code, termName: target.name, rounds: []))
        }

        let xn = String(target.code.prefix(4))
        let xq = String(target.code.dropFirst(4))
        guard xn.count == 4, !xq.isEmpty else {
            throw JwxtError.message("学期编码格式异常：\(target.code)")
        }

        var rounds: [ExamRound] = []
        for option in roundOptions {
            let detailData = try await send(
                "POST",
                "/student/ksap.ksapb_date.jsp",
                body: "xn=\(xn.urlEncoded())&xq=\(xq.urlEncoded())&kslc=\(option.code.urlEncoded())",
                referer: "\(Self.baseURL)/"
            )
            do {
                let parsed = try JwxtExamsParser.parse(
                    data: detailData,
                    xnxq: target.code,
                    kslc: option.code,
                    roundName: option.name
                )
                rounds.append(parsed)
            } catch let error as JwxtExamsParser.ParseError {
                if case let .parseFailed(snippet) = error {
                    AppLog.shared.e("考试安排解析失败（\(target.code)/\(option.code)）", snippet)
                }
                throw error
            }
        }

        let term = ExamTerm(xnxq: target.code, termName: target.name, rounds: rounds)
        return (availableTerms, term)
    }

    private func decodeDropList(_ data: Data) throws -> [JwxtDropOption] {
        let text = JwxtGradesParser.decodeHTML(data).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("无效访问请求") || text.contains("请重新登录") || text.contains("/cas/login") || text.hasPrefix("<") {
            throw JwxtExamsParser.ParseError.invalidSession
        }
        guard let utf8 = text.data(using: .utf8),
              let list = try? JSONDecoder().decode([JwxtDropOption].self, from: utf8) else {
            AppLog.shared.e("教务下拉列表解析失败", String(text.prefix(600)))
            throw JwxtError.message("获取学期或考试轮次失败，返回格式异常")
        }
        return list
    }

    // MARK: - 查空教室（公共查询 → 分教室查看空闲周次/节次）

    private func withSessionRetry<T>(
        username: String,
        password: String,
        _ operation: () async throws -> T
    ) async throws -> T {
        try await ensureLoggedIn(username: username, password: password)
        do {
            return try await operation()
        } catch JwxtExamsParser.ParseError.invalidSession {
            try await login(username: username, password: password)
            return try await operation()
        }
    }

    private func fetchEmptyClassroomDropList(
        comboBoxName: String,
        paramValue: String = "",
        isMultiple: Bool = false
    ) async throws -> [JwxtDropOption] {
        var fields: [(String, String)] = [
            ("comboBoxName", comboBoxName),
            ("paramValue", paramValue),
            ("isYXB", "0"),
            ("isCDDW", "0"),
            ("isSXQ", "0"),
            ("isDJKSLB", "0"),
            ("isZY", "0")
        ]
        if isMultiple { fields.append(("isMultiple", "2")) }
        let body = fields.map { "\($0.0)=\($0.1.urlEncoded())" }.joined(separator: "&")
        let data = try await send(
            "POST",
            "/frame/droplist/getDropLists.action",
            body: body,
            referer: "\(Self.baseURL)/",
            xhr: true
        )
        return try decodeDropList(data)
    }

    func fetchEmptyClassroomTerms(username: String, password: String) async throws -> [JwxtDropOption] {
        try await withSessionRetry(username: username, password: password) {
            try await fetchEmptyClassroomDropList(comboBoxName: "Ms_KBBP_FBXQLLJXAP")
        }
    }

    func fetchEmptyClassroomCampuses(username: String, password: String) async throws -> [JwxtDropOption] {
        try await withSessionRetry(username: username, password: password) {
            try await fetchEmptyClassroomDropList(comboBoxName: "MsSchoolArea")
        }
    }

    func fetchEmptyClassroomBuildings(
        username: String,
        password: String,
        campusCode: String
    ) async throws -> [JwxtDropOption] {
        try await withSessionRetry(username: username, password: password) {
            try await fetchEmptyClassroomDropList(
                comboBoxName: "MsSchoolArea_LF",
                paramValue: "ssxq=\(campusCode)",
                isMultiple: true
            )
        }
    }

    func fetchEmptyClassroomRooms(
        username: String,
        password: String,
        campusCode: String,
        buildingCode: String
    ) async throws -> [JwxtDropOption] {
        try await withSessionRetry(username: username, password: password) {
            try await fetchEmptyClassroomDropList(
                comboBoxName: "MsSchoolArea_LF_JS",
                paramValue: "ssxq=\(campusCode)&ssjzw_m=\(buildingCode)",
                isMultiple: true
            )
        }
    }

    func fetchEmptyClassroomSchedule(
        username: String,
        password: String,
        termCode: String,
        campusCode: String,
        buildingCode: String,
        roomCode: String
    ) async throws -> EmptyClassroomRoom {
        try await withSessionRetry(username: username, password: password) {
            let parts = termCode.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let xn = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let xq = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : "0"
            guard let year = Int(xn) else {
                throw JwxtError.message("学期编码格式异常：\(termCode)")
            }
            let fields: [(String, String)] = [
                ("xn", xn),
                ("xn1", String(year + 1)),
                ("_xq", xq == "0" ? "第一学期" : "第二学期"),
                ("xq_m", xq),
                ("xqskzs", "18"),
                ("selXQ", campusCode),
                ("selLF", buildingCode),
                ("selJSI", roomCode),
                ("selJSLX", ""),
                ("txtZC", ""),
                ("jslx", ""),
                ("lowlimit", ""),
                ("rad_jc", "0")
            ]
            let body = fields.map { "\($0.0)=\($0.1.urlEncoded())" }.joined(separator: "&")
            let data = try await send(
                "POST",
                "/kbbp/dykb.fjsickkxzcjc_data.jsp",
                body: body,
                referer: "\(Self.baseURL)/kbbp/dykb.fjsickkxzcjc.html?menucode=SB12&bqflag=1",
                xhr: true
            )
            let html = JwxtGradesParser.decodeHTML(data)
            if html.contains("cas/login.action") || html.contains("无效访问请求") {
                throw JwxtExamsParser.ParseError.invalidSession
            }
            return try EmptyClassroomParser.parse(html)
        }
    }

    // MARK: - 内部

    private func openLoginPage() async throws -> String {
        let data = try await send("GET", "/cas/login.action")
        let html = String(decoding: data, as: UTF8.self)
        guard let sid = capture(#"var\s+_sessionid\s*=\s*"([^"]*)""#, html), !sid.isEmpty else {
            throw JwxtError.message("无法连接教务系统")
        }
        return sid
    }

    private func pick(_ key: String, in html: String) -> String? {
        capture("var\\s+\(key)\\s*=\\s*'([^']*)'", html)
    }

    private func capture(_ pattern: String, _ text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    private func text(_ path: String) async throws -> String {
        JwxtGradesParser.decodeHTML(try await send("GET", path))
    }

    private func send(_ method: String, _ path: String, body: String? = nil,
                      referer: String? = nil, xhr: Bool = false) async throws -> Data {
        var request = URLRequest(url: URL(string: path.hasPrefix("http") ? path : Self.baseURL + path)!)
        request.httpMethod = method
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 "
            + "(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }
        if xhr { request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With") }
        if let body {
            request.httpBody = Data(body.utf8)
            request.setValue("application/x-www-form-urlencoded; charset=utf-8",
                             forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw JwxtError.message("教务系统返回 HTTP \(http.statusCode)")
        }
        return data
    }

    private func md5Hex(_ s: String) -> String {
        Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

extension String {
    /// 表单值编码：base64 里的 + / = 必须转义，否则服务端解出来是错的
    func urlEncoded() -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}
