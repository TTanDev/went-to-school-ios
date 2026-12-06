import Foundation

/// 教务系统考试安排 HTML 解析器（与课表、成绩解析器完全独立）。
///
/// 关键约束：
/// 1. 0 字节响应代表参数错误（如缺 kslc），必须与「没有检索到记录」区分
/// 2. 缺失 Referer 会返回「无效访问请求」
/// 3. 目标表格通过表头「课程 / 学分 / 考试时间 / 考试地点 / 座位号」定位
/// 4. 考试时间解析失败时保留原始字符串并标记异常，绝不丢行
/// 5. 考试地点三段去重拼为「校区·楼栋·房间」
/// 6. 座位号为 "**" 时置为 nil
enum JwxtExamsParser {
    enum ParseError: LocalizedError {
        case invalidSession
        case emptyResponse
        case parseFailed(rawSnippet: String)

        var errorDescription: String? {
            switch self {
            case .invalidSession:
                return "教务会话已失效，请重试"
            case .emptyResponse:
                return "考试安排接口返回空响应（参数异常）"
            case .parseFailed:
                return "考试安排页面解析失败，原始响应已记录到运行日志"
            }
        }
    }

    static func parse(
        data: Data,
        xnxq: String,
        kslc: String,
        roundName: String
    ) throws -> ExamRound {
        // 陷阱 3：0 字节代表参数错误，不能误判为「没有考试」
        guard !data.isEmpty else {
            throw ParseError.emptyResponse
        }
        let html = JwxtGradesParser.decodeHTML(data)
        return try parse(html: html, xnxq: xnxq, kslc: kslc, roundName: roundName)
    }

    static func parse(
        html: String,
        xnxq: String,
        kslc: String,
        roundName: String
    ) throws -> ExamRound {
        if html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ParseError.emptyResponse
        }
        if html.contains("无效访问请求") || html.contains("请重新登录") || html.contains("/cas/login") {
            throw ParseError.invalidSession
        }
        if html.contains("没有检索到记录") || html.contains("没有查询到相关记录") {
            return ExamRound(xnxq: xnxq, kslc: kslc, roundName: roundName, entries: [], rawHTML: html)
        }

        let tables = matches(#"<table[^>]*>([\s\S]*?)</table>"#, in: html)
        var foundTargetTable = false
        var entries: [ExamEntry] = []

        for tableHTML in tables {
            let rows = matches(#"<tr[^>]*>([\s\S]*?)</tr>"#, in: tableHTML)
            guard !rows.isEmpty else { continue }

            // 定位表头：包含 课程 / 学分 / 考试时间 / 考试地点 / 座位号
            var headerIndex: Int?
            for (idx, rowHTML) in rows.enumerated() {
                let cells = extractCells(from: rowHTML)
                let joined = cells.joined(separator: " ")
                if joined.contains("课程") && joined.contains("考试时间") && joined.contains("考试地点") {
                    headerIndex = idx
                    break
                }
            }
            guard let startIdx = headerIndex else { continue }
            foundTargetTable = true

            for rowHTML in rows.dropFirst(startIdx + 1) {
                let cells = extractCells(from: rowHTML)
                guard cells.count >= 4 else { continue }
                let rawCourse = cells[0].trimmingCharacters(in: .whitespacesAndNewlines)
                if rawCourse.isEmpty || rawCourse == "课程" { continue }

                let (code, name) = parseCourse(rawCourse)
                let credit = Double(cells[1].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                let rawTime = cells[2].trimmingCharacters(in: .whitespacesAndNewlines)
                let rawLocation = cells[3].trimmingCharacters(in: .whitespacesAndNewlines)
                let rawSeat = cells.count >= 5 ? cells[4].trimmingCharacters(in: .whitespacesAndNewlines) : ""

                let parsedTime = parseTime(rawTime)
                let (campus, building, room) = parseLocation(rawLocation)
                let seat = parseSeat(rawSeat)

                entries.append(ExamEntry(
                    xnxq: xnxq,
                    kslc: kslc,
                    roundName: roundName,
                    courseCode: code,
                    courseName: name,
                    credit: credit,
                    date: parsedTime.date,
                    dateText: parsedTime.dateText,
                    week: parsedTime.week,
                    weekday: parsedTime.weekday,
                    startTime: parsedTime.startTime,
                    endTime: parsedTime.endTime,
                    rawTime: rawTime,
                    timeParseFailed: parsedTime.failed,
                    campus: campus,
                    building: building,
                    room: room,
                    rawLocation: rawLocation,
                    seat: seat
                ))
            }
        }

        guard foundTargetTable else {
            throw ParseError.parseFailed(rawSnippet: String(html.prefix(1500)))
        }

        return ExamRound(
            xnxq: xnxq,
            kslc: kslc,
            roundName: roundName,
            entries: entries,
            rawHTML: html
        )
    }

    // MARK: - 字段解析

    /// `[060250]思想道德与法治` -> ("060250", "思想道德与法治")
    static func parseCourse(_ raw: String) -> (String, String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let groups = captureGroups(#"^\[([^\]]+)\](.+)$"#, in: trimmed), groups.count == 2 {
            return (groups[0].trimmingCharacters(in: .whitespaces),
                    groups[1].trimmingCharacters(in: .whitespaces))
        }
        return ("", trimmed)
    }

    struct ParsedTime {
        let date: Date?
        let dateText: String
        let week: Int?
        let weekday: Int?
        let startTime: String
        let endTime: String
        let failed: Bool
    }

    /// `2026-01-13(19周 星期二)10:30-12:00`
    static func parseTime(_ raw: String) -> ParsedTime {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(\d{4}-\d{2}-\d{2})\s*[(\（](\d+)周\s*(星期[一二三四五六日])[)\）]\s*(\d{1,2}:\d{2})\s*[-–~]\s*(\d{1,2}:\d{2})$"#
        guard let g = captureGroups(pattern, in: trimmed), g.count == 5 else {
            return ParsedTime(date: nil, dateText: "", week: nil, weekday: nil,
                              startTime: "", endTime: "", failed: true)
        }
        let dateText = g[0]
        let week = Int(g[1])
        let weekday = weekdayNumber(g[2])
        let startTime = g[3]
        let endTime = g[4]

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd H:mm"
        let date = f.date(from: "\(dateText) \(startTime)")

        return ParsedTime(
            date: date,
            dateText: dateText,
            week: week,
            weekday: weekday,
            startTime: startTime,
            endTime: endTime,
            failed: date == nil
        )
    }

    private static func weekdayNumber(_ text: String) -> Int? {
        switch text {
        case "星期一": return 1
        case "星期二": return 2
        case "星期三": return 3
        case "星期四": return 4
        case "星期五": return 5
        case "星期六": return 6
        case "星期日", "星期天": return 7
        default: return nil
        }
    }

    /// `主校区 马克思主义学院楼 马克思主义学院楼104` -> ("主校区", "马克思主义学院楼", "104")
    static func parseLocation(_ raw: String) -> (String, String, String) {
        let rawTokens = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        // 先去除完全相同的重复词
        var tokens: [String] = []
        for t in rawTokens where !tokens.contains(t) {
            tokens.append(t)
        }
        guard !tokens.isEmpty else { return ("", "", "") }
        if tokens.count == 1 {
            return (tokens[0], "", "")
        }
        if tokens.count == 2 {
            let campus = tokens[0]
            let second = tokens[1]
            let cleaned = second.hasPrefix(campus) ? String(second.dropFirst(campus.count)) : second
            return (campus, cleaned.isEmpty ? second : cleaned, "")
        }
        let campus = tokens[0]
        let building = tokens[1]
        var room = tokens.dropFirst(2).joined(separator: " ")
        // 去掉第三段里重复出现的楼栋前缀，例如「马克思主义学院楼104」->「104」
        if room.hasPrefix(building) {
            let stripped = String(room.dropFirst(building.count)).trimmingCharacters(in: .whitespaces)
            if !stripped.isEmpty { room = stripped }
        }
        return (campus, building, room)
    }

    /// 座位号为 "**" 或空时返回 nil
    static func parseSeat(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        let nonStar = trimmed.replacingOccurrences(of: "*", with: "")
        if nonStar.isEmpty { return nil }
        return trimmed
    }

    // MARK: - HTML 辅助

    private static func extractCells(from rowHTML: String) -> [String] {
        matches(#"<t[dh][^>]*>([\s\S]*?)</t[dh]>"#, in: rowHTML).map(plainText)
    }

    private static func plainText(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&#160;", " "), ("&amp;", "&"),
            ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")
        ]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { m in
            guard m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
    }

    private static func captureGroups(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range), m.numberOfRanges > 1 else { return nil }
        return (1..<m.numberOfRanges).compactMap { i in
            guard let r = Range(m.range(at: i), in: text) else { return nil }
            return String(text[r])
        }
    }
}
