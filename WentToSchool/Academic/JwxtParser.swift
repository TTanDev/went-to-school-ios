import Foundation

/// 教务「个人课表二维表」解析。
/// 节次靠 rowspan 表达，必须先把表格还原成逻辑网格，否则列会错位。
struct ParsedCourse {
    let name: String
    let teacher: String
    let room: String
    let day: Int
    let startPeriod: Int
    let endPeriod: Int
    let weeks: [Int]
}

struct ParsedGrid {
    let courses: [ParsedCourse]
    let studentNo: String?
    let studentName: String?
    let className: String?
}

enum JwxtParser {
    static func parse(_ html: String) -> ParsedGrid {
        let rows = matches(#"<tr[^>]*>([\s\S]*?)</tr>"#, in: html)

        var occupied = Set<String>()
        var texts: [[String]] = []
        var inners: [[String]] = []

        func ensure(_ r: Int, _ c: Int) {
            while texts.count <= r { texts.append([]); inners.append([]) }
            while texts[r].count <= c { texts[r].append(""); inners[r].append("") }
        }

        for (r, row) in rows.enumerated() {
            ensure(r, 0)
            var c = 0
            for cell in matchesPairs(#"<td([^>]*)>([\s\S]*?)</td>"#, in: row) {
                let attrs = cell.0
                let inner = cell.1
                while occupied.contains("\(r):\(c)") { c += 1 }
                let rowspan = intAttribute("rowspan", in: attrs) ?? 1
                let colspan = intAttribute("colspan", in: attrs) ?? 1
                for dr in 0..<rowspan {
                    for dc in 0..<colspan {
                        ensure(r + dr, c + dc)
                        occupied.insert("\(r + dr):\(c + dc)")
                        if dr == 0 && dc == 0 {
                            texts[r][c] = plainText(inner)
                            inners[r][c] = inner
                        }
                    }
                }
                c += colspan
            }
        }

        // 星期 → 列号
        var dayColumn: [Int: Int] = [:]
        let dayNames = ["星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日"]
        for r in 0..<min(texts.count, 3) {
            for (c, t) in texts[r].enumerated() {
                if let idx = dayNames.firstIndex(of: t) { dayColumn[c] = idx + 1 }
            }
        }

        var courses: [ParsedCourse] = []
        for r in 0..<texts.count {
            for c in 0..<texts[r].count {
                let inner = inners[r][c]
                guard inner.contains("font-weight"), let day = dayColumn[c] else { continue }
                for block in matches(#"<div[^>]*padding-bottom:5px[^>]*>([\s\S]*?)</div>"#, in: inner) {
                    if let course = parseBlock(block, day: day) { courses.append(course) }
                }
            }
        }

        let head = texts.first?.joined(separator: " ") ?? ""
        return ParsedGrid(
            courses: courses,
            studentNo: capture(#"学号：\s*([A-Za-z0-9]+)"#, head),
            studentName: capture(#"姓名：\s*([^\s]+)"#, head),
            className: capture(#"所在班级：\s*([^\s]+)"#, head)
        )
    }

    private static func parseBlock(_ block: String, day: Int) -> ParsedCourse? {
        let parts = matches(#"<br\s*/?>"#, in: block).isEmpty
            ? [block]
            : splitByBr(block)
        let cleaned = parts.map(plainText).filter { !$0.isEmpty }
        guard let name = cleaned.first, !name.isEmpty else { return nil }

        var weeksText = ""
        var periods: [Int] = []
        var room: String?

        for (i, part) in cleaned.enumerated() where i > 0 {
            if let m = captureGroups(#"([\d,\-]+)\s*\[(\d+)\s*-\s*(\d+)\]"#, part),
               m.count == 3,
               let a = Int(m[1]), let b = Int(m[2]) {
                weeksText = m[0]
                periods = Array(a...b)
                continue
            }
            if room == nil && i >= 2 { room = part }
        }
        guard let first = periods.first, let last = periods.last else { return nil }

        return ParsedCourse(
            name: name,
            teacher: cleaned.count > 1 ? cleaned[1] : "",
            room: room ?? "",
            day: day,
            startPeriod: first,
            endPeriod: last,
            weeks: expandWeeks(weeksText)
        )
    }

    private static func splitByBr(_ block: String) -> [String] {
        block.components(separatedBy: "<br>")
            .flatMap { $0.components(separatedBy: "<br/>") }
            .flatMap { $0.components(separatedBy: "<br />") }
    }

    private static func expandWeeks(_ text: String) -> [Int] {
        var set = Set<Int>()
        for seg in text.split(separator: ",") {
            let s = seg.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { continue }
            if s.contains("-") {
                let parts = s.split(separator: "-").compactMap { Int($0) }
                if parts.count == 2 {
                    for w in parts[0]...parts[1] { set.insert(w) }
                }
            } else if let v = Int(s) {
                set.insert(v)
            }
        }
        return set.sorted()
    }

    // MARK: - 文本处理

    private static func plainText(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        let entities = ["&ensp;": " ", "&nbsp;": " ", "&emsp;": " ",
                        "&amp;": "&", "&lt;": "<", "&gt;": ">",
                        "&quot;": "\"", "&#39;": "'"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        return s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func intAttribute(_ name: String, in attrs: String) -> Int? {
        let pattern = name + #"\s*=\s*["']?(\d+)"#
        return capture(pattern, attrs).flatMap { Int($0) }
    }

    private static func capture(_ pattern: String, _ text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    private static func captureGroups(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range) else { return nil }
        return (1..<m.numberOfRanges).compactMap { i in
            Range(m.range(at: i), in: text).map { String(text[$0]) }
        }
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: [.dotMatchesLineSeparators]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map { m in
            // 没有捕获组时退回整段匹配，否则 range(at: 1) 会抛 NSRangeException
            let index = m.numberOfRanges > 1 ? 1 : 0
            return Range(m.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    private static func matchesPairs(_ pattern: String, in text: String) -> [(String, String)] {
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: [.dotMatchesLineSeparators]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map { m in
            let first = m.numberOfRanges > 1
                ? (Range(m.range(at: 1), in: text).map { String(text[$0]) } ?? "")
                : ""
            let second = m.numberOfRanges > 2
                ? (Range(m.range(at: 2), in: text).map { String(text[$0]) } ?? "")
                : ""
            return (first, second)
        }
    }
}
