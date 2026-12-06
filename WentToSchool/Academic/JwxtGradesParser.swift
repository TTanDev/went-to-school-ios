import Foundation

/// 教务系统学业成绩 HTML 解析器（与课表解析器完全独立）。
///
/// 严格遵循以下规则：
/// 1. 按「学年学期：」分组切分学期
/// 2. 跳过以「序号」开头的表头行
/// 3. 成绩列兼容数字（78.0）与等级（优秀/良好/中等/及格/不及格）双形态
/// 4. 统计表只采信以「合计」开头的 9 列行，不自行累加明细行、不自行重算绩点/加权平均
/// 5. 解码策略：先尝试 UTF-8，失败或出现替换字符 U+FFFD 则回退 GB18030
enum JwxtGradesParser {
    enum ParseError: LocalizedError {
        case invalidSession
        case emptyRecord
        case parseFailed(rawSnippet: String)

        var errorDescription: String? {
            switch self {
            case .invalidSession:
                return "教务会话已失效，请重试"
            case .emptyRecord:
                return "暂未查询到已发布的学业成绩"
            case .parseFailed:
                return "成绩页面解析失败，原始响应已记录到运行日志"
            }
        }
    }

    /// 策略：先按 UTF-8 解码，失败或含替换字符 U+FFFD 时回退 GB18030
    static func decodeHTML(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8), !utf8.contains("\u{FFFD}") {
            return utf8
        }
        let gbk = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let decoded = String(data: data, encoding: gbk) {
            return decoded
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func parse(_ html: String, now: Date = Date()) throws -> AcademicGrades {
        if html.contains("无效访问请求") || html.contains("请重新登录") || html.contains("/cas/login") {
            throw ParseError.invalidSession
        }
        if html.contains("没有检索到记录") || html.contains("没有查询到相关记录") {
            throw ParseError.emptyRecord
        }

        let trBlocks = matches(#"<tr[^>]*>([\s\S]*?)</tr>"#, in: html)

        struct MutableTerm {
            let name: String
            var courses: [GradeCourse] = []
            var summary: GradeSummary?
        }

        var terms: [MutableTerm] = []
        var overallSummary: GradeSummary?

        for rowHTML in trBlocks {
            let cells = extractCells(from: rowHTML)
            guard !cells.isEmpty else { continue }

            let joined = cells.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if joined.isEmpty { continue }

            // 1. 分组标题行：「学年学期：2025-2026学年第一学期」
            if let termName = extractTermName(from: joined) {
                terms.append(MutableTerm(name: termName))
                continue
            }

            let first = cells[0].trimmingCharacters(in: .whitespacesAndNewlines)

            // 2. 跳过表头行
            if first == "序号" || first.hasPrefix("序号") || first.hasPrefix("修读课程环节数") {
                continue
            }

            // 3. 统计表「合计」行（9 列）
            // 合计 | 修读课程环节数 | 学分 | 获得学分 | 获得绩点 | 获得学分绩点 | 获得平均学分绩点 | 平均成绩 | 加权平均成绩
            if first == "合计", cells.count >= 9 {
                let summary = GradeSummary(
                    totalCourses: Int(parseDouble(cells[1]).rounded()),
                    credits: parseDouble(cells[2]),
                    earnedCredits: parseDouble(cells[3]),
                    earnedGpa: parseDouble(cells[4]),
                    creditGpa: parseDouble(cells[5]),
                    gpa: parseDouble(cells[6]),
                    average: parseDouble(cells[7]),
                    weighted: parseDouble(cells[8])
                )
                overallSummary = summary
                if !terms.isEmpty, terms[terms.count - 1].summary == nil {
                    terms[terms.count - 1].summary = summary
                }
                continue
            }

            // 4. 明细行（13 列，第一列为数字序号）
            if cells.count >= 12, let rowIndex = Int(first) {
                let termName = terms.last?.name ?? "未分组学期"
                if terms.isEmpty {
                    terms.append(MutableTerm(name: termName))
                }
                let (code, courseName) = splitCourseCodeAndName(cells[1])
                let rawScore = cells[8].trimmingCharacters(in: .whitespacesAndNewlines)
                let note = cells.count >= 13 ? cells[12] : ""

                let course = GradeCourse(
                    index: rowIndex,
                    termName: termName,
                    code: code,
                    name: courseName,
                    credit: parseDouble(cells[2]),
                    hours: parseDouble(cells[3]),
                    category: cells[4],
                    nature: cells[5],
                    examType: cells[6],
                    acquireType: cells[7],
                    score: rawScore,
                    scoreValue: parseScoreValue(rawScore),
                    earnedCredit: parseDouble(cells[9]),
                    gpa: parseDouble(cells[10]),
                    creditGpa: parseDouble(cells[11]),
                    note: note
                )
                terms[terms.count - 1].courses.append(course)
            }
        }

        let builtTerms = terms
            .filter { !$0.courses.isEmpty || $0.summary != nil }
            .map { GradeTerm(name: $0.name, courses: $0.courses, summary: $0.summary) }

        guard !builtTerms.isEmpty else {
            let snippet = String(html.prefix(1500))
            throw ParseError.parseFailed(rawSnippet: snippet)
        }

        return AcademicGrades(
            terms: builtTerms,
            overallSummary: overallSummary,
            updatedAt: now
        )
    }

    // MARK: - 辅助

    private static func extractTermName(from text: String) -> String? {
        let prefixes = ["学年学期：", "学年学期:"]
        for prefix in prefixes {
            if let range = text.range(of: prefix) {
                let value = String(text[range.upperBound...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    /// `[030207]检测与转换技术` → ("030207", "检测与转换技术")
    private static func splitCourseCodeAndName(_ raw: String) -> (String, String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
            let code = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
            let name = String(trimmed[trimmed.index(after: close)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (code, name.isEmpty ? trimmed : name)
        }
        return ("", trimmed)
    }

    /// 数字直接转换；等级按标准映射表转换
    static func parseScoreValue(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let v = Double(trimmed) { return v }
        switch trimmed {
        case "优秀", "优": return 95
        case "良好", "良": return 85
        case "中等", "中": return 75
        case "及格", "合格": return 65
        case "不及格", "不合格": return 50
        default: return nil
        }
    }

    private static func parseDouble(_ raw: String) -> Double {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(cleaned) ?? 0
    }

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
}
