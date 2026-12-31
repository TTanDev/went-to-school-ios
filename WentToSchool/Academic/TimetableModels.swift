import Foundation
import SwiftUI

/// 外观偏好：跟随系统 / 强制浅色 / 强制深色
enum AppAppearance: Int, CaseIterable, Identifiable {
    case system = 0
    case light = 1
    case dark = 2

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    /// nil 表示跟随系统
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - 课程

struct ClassSlot: Codable, Identifiable, Hashable {
    /// 周次也要进 id：教务会把同一门课拆成「1-12 周」「13-16 周」两条记录，
    /// 若 id 不含 weeks，这两条会撞成同一个 id，ForEach 会报警告甚至漏画
    var id: String { "\(name)|\(day)|\(startPeriod)|\(endPeriod)|\(room)|\(teacher)|\(weeks)" }

    let name: String
    let teacher: String
    let room: String
    let day: Int          // 1 = 周一 … 7 = 周日
    let startPeriod: Int
    let endPeriod: Int
    let weeks: [Int]

    var length: Int { endPeriod - startPeriod + 1 }

    /// 同一门课（同课名、同教室、同老师）的所有上课时段归成一组。
    /// 只按这三项判别，是因为「课被挪到别的时段」时星期和节次都会变，
    /// 若把 day/period 也放进 key，一门课挪时间就会被误判成停课 + 新增两条
    var courseKey: String { "\(name)|\(room)|\(teacher)" }

    /// 1-3,6-10,12-17
    var weeksLabel: String {
        let sorted = weeks.sorted()
        guard let first = sorted.first else { return "" }
        var parts: [String] = []
        var start = first
        var prev = first
        for w in sorted.dropFirst() {
            if w == prev + 1 { prev = w; continue }
            parts.append(start == prev ? "\(start)" : "\(start)-\(prev)")
            start = w
            prev = w
        }
        parts.append(start == prev ? "\(start)" : "\(start)-\(prev)")
        return parts.joined(separator: ",")
    }

    /// 把周次压成 [[1,2,3],[5,6]] 这样的连续区段，便于算「少了哪几周」
    var weekRanges: [[Int]] {
        let sorted = weeks.sorted()
        var out: [[Int]] = []
        for w in sorted {
            if let last = out.last?.last, w == last + 1 {
                out[out.count - 1].append(w)
            } else {
                out.append([w])
            }
        }
        return out
    }
}

// MARK: - 课表

struct Timetable: Codable {
    var term: String
    var studentName: String
    var studentNo: String
    var className: String
    var firstMonday: Date
    var slots: [ClassSlot]
    var updatedAt: Date
    /// 教务的学年 / 学期号（如 "2026" / "0"）。
    /// 只用于「恢复自动推算第一周」——手改过锚点后要能再算回默认值。
    /// 老数据没有这两个键，Optional 会解码成 nil，不影响读取
    var xn: String? = nil
    var xq: String? = nil
    /// 学籍基本信息（由 STU_BaseInfoAction.do 解析，老缓存自动解码为 nil）
    var enrollmentDate: String? = nil
    var gender: String? = nil
    var birthday: String? = nil

    var totalWeeks: Int {
        let maxWeek = slots.compactMap { $0.weeks.max() }.max() ?? 16
        return max(maxWeek, 16)
    }

    var maxPeriod: Int {
        max(slots.map(\.endPeriod).max() ?? 10, 10)
    }

    /// 某天属于第几周（学期前会 ≤ 0）
    func weekOf(_ date: Date) -> Int {
        let cal = Calendar.current
        let base = cal.startOfDay(for: firstMonday)
        let d = cal.startOfDay(for: date)
        let days = cal.dateComponents([.day], from: base, to: d).day ?? 0
        return Int(floor(Double(days) / 7.0)) + 1
    }

    func monday(ofWeek week: Int) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: (week - 1) * 7,
                        to: cal.startOfDay(for: firstMonday)) ?? firstMonday
    }

    func slots(inWeek week: Int) -> [ClassSlot] {
        slots.filter { $0.weeks.contains(week) }
    }
}

// MARK: - 历史课表

struct HistoryTimetable: Codable, Equatable, Identifiable {
    let termCode: String
    let termName: String
    let xn: String
    let xq: String
    let slots: [ClassSlot]
    let updatedAt: Date

    var id: String { termCode }

    var totalWeeks: Int {
        let maxWeek = slots.compactMap { $0.weeks.max() }.max() ?? 16
        return max(maxWeek, 16)
    }

    var maxPeriod: Int {
        max(slots.map(\.endPeriod).max() ?? 10, 10)
    }

    func slots(inWeek week: Int) -> [ClassSlot] {
        slots.filter { $0.weeks.contains(week) }
    }
}

// MARK: - 作息

struct PeriodTime: Codable, Equatable, Hashable {
    var start: Int   // 从 0 点起的分钟数
    var end: Int

    static func label(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    var startLabel: String { Self.label(start) }
    var endLabel: String { Self.label(end) }
    var range: String { "\(startLabel)–\(endLabel)" }

    /// 固定作息来自 PeriodSchedule（App 与小组件共用同一份）
    static let `default`: [PeriodTime] = PeriodSchedule.all.map {
        PeriodTime(start: $0.start, end: $0.end)
    }
}

// MARK: - 刷新前后的课表对比

/// 只回答两件事：哪些课的内容少了，哪些多了。
/// 不做「这节课调到了那节课」的推断——教务系统里同一门课可能被拆成
/// 好几条周次不同的记录，硬配对只会配出一串无意义的「周次 13 → 14」
struct TimetableDiff {
    enum Kind { case added, removed }

    struct Change: Identifiable {
        let id = UUID()
        let kind: Kind
        /// 课程名
        let name: String
        /// 「周五 5-6 节 14:30–16:00 · 减少 13 周」
        let detail: String
    }

    let changes: [Change]
    /// 没有旧课表可比（首次获取），此时不能宣称「无变化」
    let hasBaseline: Bool

    var isEmpty: Bool { changes.isEmpty }

    /// 用于初始化 / 退出登录等「确定没有任何变化」的场景
    static let empty = TimetableDiff(changes: [], hasBaseline: false)

    static func compare(_ old: Timetable?, _ new: Timetable, period: (Int) -> PeriodTime?) -> TimetableDiff {
        guard let old else { return TimetableDiff(changes: [], hasBaseline: false) }

        // 归并到「同一门课的同一个时段」，并把周次合并成一个集合。
        // 这一步是关键：教务系统常把 1-12 周和 13-16 周拆成两条，
        // 不先合并就会拿 A 条的周次去对 B 条的周次，配出链式的假变化
        let oldSlots = mergeByTimeSlot(old.slots)
        let newSlots = mergeByTimeSlot(new.slots)

        var result: [Change] = []
        // 整门课消失时，它的所有时段已经被这一条概括了，
        // 记下来避免下面再按时段逐个报一遍
        var coveredOldKeys = Set<String>()

        let oldCourses = Dictionary(grouping: old.slots, by: \.courseKey)
        let newCourses = Dictionary(grouping: new.slots, by: \.courseKey)
        for (key, group) in oldCourses where newCourses[key] == nil {
            result.append(Change(kind: .removed, name: group[0].name,
                                 detail: "已从课表移除"))
            // 注意这里要用 timeKey 遍历组的成员，group 里的 key 是 courseKey
            for slot in group { coveredOldKeys.insert(timeKey(slot)) }
        }

        for (key, newSlot) in newSlots {
            guard let oldSlot = oldSlots[key] else {
                // 这个时段是新出现的
                result.append(Change(kind: .added, name: newSlot.name,
                                     detail: slotDesc(newSlot, period) + " · 新增"))
                continue
            }
            coveredOldKeys.insert(key)
            let oldWeeks = Set(oldSlot.weeks)
            let newWeeks = Set(newSlot.weeks)
            let removed = oldWeeks.subtracting(newWeeks).sorted()
            let added = newWeeks.subtracting(oldWeeks).sorted()
            let desc = slotDesc(newSlot, period)

            if !removed.isEmpty {
                result.append(Change(kind: .removed, name: newSlot.name,
                                     detail: "\(desc) · 减少 \(weekText(removed)) 周"))
            }
            if !added.isEmpty {
                result.append(Change(kind: .added, name: newSlot.name,
                                     detail: "\(desc) · 增加 \(weekText(added)) 周"))
            }
        }

        // 只存在于旧课表的时段：整段被拿掉了
        for (key, oldSlot) in oldSlots where !coveredOldKeys.contains(key) {
            result.append(Change(kind: .removed, name: oldSlot.name,
                                 detail: slotDesc(oldSlot, period) + " · 移除"))
        }

        // 减少排在前面：先看丢了什么，再看多了什么
        return TimetableDiff(changes: result.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind == .removed }
            return lhs.name < rhs.name
        }, hasBaseline: true)
    }

    /// 同一门课、同一时段的周次并成一个集合
    private static func mergeByTimeSlot(_ slots: [ClassSlot]) -> [String: ClassSlot] {
        var out: [String: ClassSlot] = [:]
        for slot in slots {
            let key = timeKey(slot)
            if let existing = out[key] {
                let weeks = Array(Set(existing.weeks).union(slot.weeks)).sorted()
                out[key] = ClassSlot(name: slot.name, teacher: slot.teacher,
                                     room: slot.room, day: slot.day,
                                     startPeriod: slot.startPeriod,
                                     endPeriod: slot.endPeriod, weeks: weeks)
            } else {
                out[key] = slot
            }
        }
        return out
    }

    private static func timeKey(_ slot: ClassSlot) -> String {
        "\(slot.courseKey)|\(slot.day)|\(slot.startPeriod)|\(slot.endPeriod)"
    }

    /// 「周五 5-6 节 14:30–16:00」
    static func slotDesc(_ slot: ClassSlot, _ period: (Int) -> PeriodTime?) -> String {
        var text = "\(dayLabel(slot.day)) \(periodRange(slot))"
        if let a = period(slot.startPeriod), let b = period(slot.endPeriod) {
            text += " \(a.startLabel)–\(b.endLabel)"
        }
        return text
    }

    /// 「5-6 节」，单节时写「5 节」
    private static func periodRange(_ slot: ClassSlot) -> String {
        slot.startPeriod == slot.endPeriod
            ? "\(slot.startPeriod) 节"
            : "\(slot.startPeriod)-\(slot.endPeriod) 节"
    }

    /// 1,2,3,6,7 → 1-3,6-7
    static func weekText(_ weeks: [Int]) -> String {
        let sorted = weeks.sorted()
        guard !sorted.isEmpty else { return "" }
        var parts: [String] = []
        var start = sorted[0], prev = sorted[0]
        for w in sorted.dropFirst() {
            if w == prev + 1 { prev = w; continue }
            parts.append(start == prev ? "\(start)" : "\(start)-\(prev)")
            start = w; prev = w
        }
        parts.append(start == prev ? "\(start)" : "\(start)-\(prev)")
        return parts.joined(separator: ",")
    }

    static func dayLabel(_ day: Int) -> String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        return names[max(0, min(6, day - 1))]
    }
}

// MARK: - 学期锚点
//
// 放在 Models 而不是 AppModel，是为了让 Tests/run-tests.sh 能脱离
// WidgetKit / AppModel 直接编译这几个纯函数做验证。

/// 第一学期：9 月 1 日之后第一个周一；第二学期：2 月 20 日之后第一个周一。
/// 这只是「猜」——学校实际开学日常有出入，所以允许用户手动校准
func defaultFirstMonday(xn: String, xq: String) -> Date {
    let calendar = Calendar.current
    let year = Int(xn) ?? calendar.component(.year, from: Date())
    var components = DateComponents()
    if xq == "1" {
        components.year = year + 1; components.month = 2; components.day = 20
    } else {
        components.year = year; components.month = 9; components.day = 1
    }
    let anchor = calendar.date(from: components) ?? Date()
    // Calendar 的 weekday: 周日=1 … 周一=2
    let weekday = calendar.component(.weekday, from: anchor)
    let delta = (2 - weekday + 7) % 7
    return calendar.date(byAdding: .day, value: delta, to: anchor) ?? anchor
}

/// 把任意一天对齐到所在 ISO 周的周一（周日在周日那天仍归本周）。
/// 课表表头是按「周一 + 7×n」排的，锚点必须是周一，否则整行日期会错位。
/// 注意方向：这里要往前退到周一，所以减的是 (weekday + 5) % 7，
/// 与 defaultFirstMonday 往后找下一个周一的 (2 - weekday + 7) % 7 相反
func mondayOfWeek(containing date: Date) -> Date {
    let calendar = Calendar.current
    let day = calendar.startOfDay(for: date)
    let weekday = calendar.component(.weekday, from: day)
    let delta = (weekday + 5) % 7
    return calendar.date(byAdding: .day, value: -delta, to: day) ?? day
}

// MARK: - 查空教室（公共查询 → 分教室查看空闲周次/节次）

struct EmptyClassroomRow: Equatable {
    let label: String
    let occupiedDays: [Bool]
}

struct EmptyClassroomWeek: Equatable, Identifiable {
    let week: Int
    let rows: [EmptyClassroomRow]
    var id: Int { week }
}

struct EmptyClassroomRoom: Equatable {
    let roomName: String
    let roomType: String
    let capacity: String
    let weeks: [EmptyClassroomWeek]
}

enum EmptyClassroomParseError: LocalizedError {
    case empty
    var errorDescription: String? {
        "未查询到该教室的空闲节次数据"
    }
}

enum EmptyClassroomParser {
    private static func firstMatch(_ pattern: String, in text: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range) else { return nil }
        return (0..<m.numberOfRanges).map { index in
            Range(m.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    private static func clean(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let entities = ["&ensp;": " ", "&nbsp;": " ", "&emsp;": " ",
                        "&amp;": "&", "&lt;": "<", "&gt;": ">",
                        "&quot;": "\"", "&#39;": "'"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        return s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isOccupied(_ attrs: String) -> Bool {
        let normalized = attrs.lowercased().replacingOccurrences(of: " ", with: "")
        return normalized.contains("background-color:red") || normalized.contains("background:red")
    }

    static func parse(_ html: String) throws -> EmptyClassroomRoom {
        guard let trRegex = try? NSRegularExpression(pattern: #"<tr([^>]*)>([\s\S]*?)</tr>"#, options: [.caseInsensitive]),
              let tdRegex = try? NSRegularExpression(pattern: #"<td([^>]*)>([\s\S]*?)</td>"#, options: [.caseInsensitive]) else {
            throw EmptyClassroomParseError.empty
        }
        let trMatches = trRegex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        var roomName = ""
        var roomType = ""
        var capacity = ""
        var weeksRows: [Int: [EmptyClassroomRow]] = [:]

        rowLoop: for tr in trMatches {
            guard let trRange = Range(tr.range(at: 1), in: html),
                  let innerRange = Range(tr.range(at: 2), in: html) else { continue }
            let attrs = String(html[trRange])
            let inner = String(html[innerRange])
            let cells = tdRegex.matches(in: inner, range: NSRange(inner.startIndex..., in: inner)).compactMap { td -> (String, String)? in
                guard let a = Range(td.range(at: 1), in: inner),
                      let c = Range(td.range(at: 2), in: inner) else { return nil }
                return (String(inner[a]), String(inner[c]))
            }
            guard !cells.isEmpty else { continue }

            let isWeekStart = firstMatch(#"id\s*=\s*["']?zc_(\d+)"#, in: attrs)?.last.flatMap { Int($0) }
            var periodCells: [(String, String)] = []
            var weekNumber: Int?

            if let week = isWeekStart, cells.count >= 12 {
                let name = clean(cells[0].1)
                let type = clean(cells[1].1)
                let cap = clean(cells[2].1)
                if roomName.isEmpty {
                    roomName = name
                    roomType = type
                    capacity = cap
                } else if name != roomName {
                    if !weeksRows.isEmpty { break rowLoop }
                    roomName = name
                    roomType = type
                    capacity = cap
                }
                weekNumber = week
                periodCells = Array(cells.dropFirst(4))
            } else {
                if cells.count < 8 { continue }
                let firstText = clean(cells[0].1)
                if firstText == "节次" || firstText.contains("教室名称") || firstText.contains("星期") { continue }
                periodCells = cells
            }

            guard periodCells.count >= 8 else { continue }
            let label = clean(periodCells[0].1)
            if label.isEmpty || label == "节次" { continue }
            let dayCells = Array(periodCells.dropFirst().prefix(7))
            guard dayCells.count == 7 else { continue }
            let occupiedDays = dayCells.map { isOccupied($0.0) }
            let week = weekNumber ?? weeksRows.keys.max() ?? 1
            weeksRows[week, default: []].append(EmptyClassroomRow(label: label, occupiedDays: occupiedDays))
        }

        guard !roomName.isEmpty, !weeksRows.isEmpty else {
            throw EmptyClassroomParseError.empty
        }
        let weeks = weeksRows.keys.sorted().map { week in
            EmptyClassroomWeek(week: week, rows: weeksRows[week] ?? [])
        }.filter { !$0.rows.isEmpty }
        guard !weeks.isEmpty else { throw EmptyClassroomParseError.empty }
        return EmptyClassroomRoom(roomName: roomName, roomType: roomType, capacity: capacity, weeks: weeks)
    }
}

// MARK: - 空教室名称解析（楼房+房号+[人数][房名]）

struct EmptyClassroomRoomOption: Equatable, Identifiable {
    let code: String
    let roomNumber: String
    let roomName: String
    let floor: Int
    var id: String { code }
}

enum EmptyClassroomRoomNameParser {
    private static func sortKeys(_ roomNumber: String) -> (primary: Int, secondary: Int) {
        let leading = roomNumber.prefix { $0.isNumber }
        let primary = Int(leading) ?? Int(roomNumber.filter(\.isNumber)) ?? Int.max
        let rest = roomNumber.dropFirst(leading.count)
        let secondary = Int(rest.filter(\.isNumber)) ?? 0
        return (primary, secondary)
    }

    static func parse(options: [JwxtDropOption]) -> [EmptyClassroomRoomOption] {
        options.map { parse(option: $0) }.sorted { lhs, rhs in
            if lhs.floor != rhs.floor { return lhs.floor > rhs.floor }
            let lk = sortKeys(lhs.roomNumber)
            let rk = sortKeys(rhs.roomNumber)
            if lk.primary != rk.primary { return lk.primary < rk.primary }
            if lk.secondary != rk.secondary { return lk.secondary < rk.secondary }
            return lhs.roomNumber < rhs.roomNumber
        }
    }

    private static func parse(option: JwxtDropOption) -> EmptyClassroomRoomOption {
        let raw = option.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var roomName = ""
        var stripped = raw
        if let bracketRegex = try? NSRegularExpression(pattern: #"\[([^\]]*)\]"#) {
            let matches = bracketRegex.matches(in: raw, range: NSRange(raw.startIndex..., in: raw))
            let metas = matches.compactMap { m -> String? in
                guard let r = Range(m.range(at: 1), in: raw) else { return nil }
                return String(raw[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            roomName = metas.last(where: { !$0.isEmpty && Int($0) == nil }) ?? ""
            stripped = bracketRegex.stringByReplacingMatches(
                in: raw,
                range: NSRange(raw.startIndex..., in: raw),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let numPattern = #"([A-Za-z]?\d{1,4}[A-Za-z]?(?:\s*[-—–－]\s*\d{1,3})?)\s*(（[^）]*）|\([^)]*\))?\s*$"#
        if let regex = try? NSRegularExpression(pattern: numPattern),
           let match = regex.firstMatch(in: stripped, range: NSRange(stripped.startIndex..., in: stripped)),
           let numberRange = Range(match.range(at: 1), in: stripped) {
            let normalizedBase = String(stripped[numberRange])
                .replacingOccurrences(of: #"\s*[-—–－]\s*"#, with: "-", options: .regularExpression)
            var number = normalizedBase
            if match.numberOfRanges > 2, let extraRange = Range(match.range(at: 2), in: stripped) {
                number += String(stripped[extraRange])
            }
            let mainDigits = normalizedBase
                .split(separator: "-", maxSplits: 1)
                .first
                .map { String($0).filter(\.isNumber) } ?? ""
            let floor: Int
            if mainDigits.count >= 3 {
                floor = Int(mainDigits.dropLast(2)) ?? 0
            } else {
                floor = 0
            }
            let name = roomName == number ? "" : roomName
            return EmptyClassroomRoomOption(code: option.code, roomNumber: number, roomName: name, floor: floor)
        }

        let suffix = stripped.replacingOccurrences(
            of: #"^.*(?:楼|馆|院|中心|堂)"#,
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        let displayNumber = suffix.isEmpty ? stripped : suffix
        let displayName = (roomName.isEmpty || roomName == displayNumber) ? "" : roomName
        return EmptyClassroomRoomOption(code: option.code, roomNumber: displayNumber, roomName: displayName, floor: 0)
    }
}
