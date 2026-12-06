import Foundation

/// 作息时间的唯一来源（App 与小组件共用）。
/// 每节 40 分钟，小课间 10 分钟，大课间 20 分钟；
/// 上午 08:40 / 下午 14:30 / 晚上 19:30 开始，半天内第 2、4 节后放大课间。
enum PeriodSchedule {
    struct Slot {
        let start: Int   // 从 0 点起的分钟数
        let end: Int
    }

    static let periodLength = 40
    static let smallBreak = 10
    static let bigBreak = 20

    /// (起始时间, 该半天的节数)
    private static let sessions: [(start: Int, count: Int)] = [
        (8 * 60 + 40, 4),    // 上午 1-4 节
        (14 * 60 + 30, 4),   // 下午 5-8 节
        (19 * 60 + 30, 3),   // 晚上 9-11 节
    ]

    static let all: [Slot] = {
        var result: [Slot] = []
        for session in sessions {
            var cursor = session.start
            for index in 0..<session.count {
                result.append(Slot(start: cursor, end: cursor + periodLength))
                guard index < session.count - 1 else { break }
                cursor += periodLength + (index % 2 == 1 ? bigBreak : smallBreak)
            }
        }
        return result
    }()

    /// 第 n 节（1 起）；越界返回 nil
    static func slot(_ index: Int) -> Slot? {
        guard index >= 1, index <= all.count else { return nil }
        return all[index - 1]
    }

    static func label(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// 第 from 节开始 ~ 第 to 节结束，如 08:40–10:10
    static func range(from: Int, to: Int) -> String {
        guard let a = slot(from), let b = slot(to) else { return "" }
        return "\(label(a.start))–\(label(b.end))"
    }
}
