import Foundation

/// 教务下拉接口返回的学期或轮次选项
struct JwxtDropOption: Codable, Identifiable, Equatable, Hashable {
    var id: String { code }
    let code: String
    let name: String
}

/// 考试安排缓存模型
struct ExamSchedule: Codable, Equatable {
    /// 已发布过考试的全部学期列表（按 code 降序，最新在前）
    let availableTerms: [JwxtDropOption]
    /// 已拉取过的学期明细
    var terms: [ExamTerm]
    var updatedAt: Date

    var latestTerm: ExamTerm? {
        terms.max(by: { $0.xnxq < $1.xnxq })
    }

    func term(for xnxq: String) -> ExamTerm? {
        terms.first { $0.xnxq == xnxq }
    }
}

struct ExamTerm: Codable, Identifiable, Equatable {
    var id: String { xnxq }
    /// 5 位学期码，如 "20250"（前 4 位 xn，第 5 位 xq）
    let xnxq: String
    let termName: String
    let rounds: [ExamRound]

    /// 合并本学期全部轮次的考试并按考试时间升序排列（最近的置顶；解析异常的排在末尾）
    var allEntriesSorted: [ExamEntry] {
        rounds.flatMap(\.entries).sorted { lhs, rhs in
            switch (lhs.sortTimestamp, rhs.sortTimestamp) {
            case let (a?, b?):
                if a != b { return a < b }
                return lhs.courseName < rhs.courseName
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.courseName < rhs.courseName
            }
        }
    }
}

struct ExamRound: Codable, Identifiable, Equatable {
    var id: String { "\(xnxq)|\(kslc)" }
    let xnxq: String
    let kslc: String
    let roundName: String
    let entries: [ExamEntry]
    /// 保留原始 HTML 便于页面改版后定位解析问题
    let rawHTML: String
}

struct ExamEntry: Codable, Identifiable, Equatable, Hashable {
    var id: String { "\(xnxq)|\(kslc)|\(courseCode)|\(courseName)|\(rawTime)|\(rawLocation)" }

    let xnxq: String
    let kslc: String
    let roundName: String
    let courseCode: String
    let courseName: String
    let credit: Double

    /// 考试日期（当天 0 点或结合 startTime 的开考时刻）
    let date: Date?
    /// 考试日期文本，如 "2026-01-13"
    let dateText: String
    let week: Int?
    /// 1 = 星期一 … 7 = 星期日
    let weekday: Int?
    let startTime: String
    let endTime: String
    /// 原始时间串（时间解析失败时保底展示，不丢行）
    let rawTime: String
    let timeParseFailed: Bool

    let campus: String
    let building: String
    let room: String
    let rawLocation: String
    /// 座位号为 "**" 时置为 nil
    let seat: String?

    /// 用于排序的开考时间戳
    var sortTimestamp: TimeInterval? {
        date?.timeIntervalSince1970
    }

    var weekdayLabel: String {
        guard let weekday, weekday >= 1, weekday <= 7 else { return "" }
        return ["周一", "周二", "周三", "周四", "周五", "周六", "周日"][weekday - 1]
    }

    /// 格式化地点：「校区·楼栋·房间」
    var formattedLocation: String {
        let parts = [campus, building, room].filter { !$0.isEmpty }
        return parts.isEmpty ? rawLocation : parts.joined(separator: "·")
    }

    /// 格式化时间行：如 "2026-01-13 周二 10:30–12:00"
    var formattedTimeLine: String {
        if timeParseFailed { return rawTime }
        var pieces: [String] = []
        if !dateText.isEmpty { pieces.append(dateText) }
        if !weekdayLabel.isEmpty { pieces.append(weekdayLabel) }
        if !startTime.isEmpty && !endTime.isEmpty {
            pieces.append("\(startTime)–\(endTime)")
        }
        return pieces.isEmpty ? rawTime : pieces.joined(separator: " ")
    }

    /// 距离开考的天数（基于自然日）；已过返回负数，今天返回 0
    func daysUntil(from now: Date = Date()) -> Int? {
        guard let date else { return nil }
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: now)
        let startExam = cal.startOfDay(for: date)
        return cal.dateComponents([.day], from: startToday, to: startExam).day
    }

    /// 考试是否已结束（基于日期 + 结束时间，无法精确判断时按自然日）
    func isFinished(at now: Date = Date()) -> Bool {
        guard let date else { return false }
        if let endDate = endDateTime {
            return endDate < now
        }
        return Calendar.current.startOfDay(for: date) < Calendar.current.startOfDay(for: now)
    }

    private var endDateTime: Date? {
        guard !dateText.isEmpty, !endTime.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd H:mm"
        return f.date(from: "\(dateText) \(endTime)")
    }
}
