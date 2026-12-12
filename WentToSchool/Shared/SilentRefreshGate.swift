import Foundation

/// 统一的「打开时静默刷新」节流闸门。
///
/// 教务课表、趣智校园余额、宿舍电费共用同一个触发器与同一个 15 分钟节流，
/// 三者的刷新时机完全一致；各自是否执行由「详细设置 → 打开时静默刷新」里的开关决定。
@MainActor
final class SilentRefreshGate {
    static let shared = SilentRefreshGate()

    private var lastRunAt: Date?
    private let minInterval: TimeInterval = 15 * 60

    private init() {}

    func shouldRun(force: Bool = false) -> Bool {
        let now = Date()
        if !force, let last = lastRunAt, now.timeIntervalSince(last) < minInterval {
            return false
        }
        lastRunAt = now
        return true
    }
}
