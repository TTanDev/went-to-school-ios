import ActivityKit
import Foundation

/// 洗澡实时活动管理（App 端）。
///
/// ## 生命周期
///
/// - `startIfNeeded`：开阀/恢复订单时启动（ShowerFlow.startTimer 挂钩）
/// - `markSettling`：点关阀进入结算流程（performClose 挂钩）
/// - `finish`：结算完成，带消费金额在锁屏停留 4 秒后自动消失（finishWithAmount 挂钩）
/// - `endAll`：登出/状态重置等兜底清理（ShowerFlow.reset 挂钩）
///
/// ## 说明
///
/// - 需要 iOS 16.2+（Activity.content API）；更早版本不启用实时活动
/// - 已用水时长由系统计时器渲染，**不需要 App 在后台持续更新**
/// - 用户在系统设置里关掉实时活动时全部静默 no-op
@available(iOS 16.2, *)
@MainActor
final class ShowerActivityManager {
    static let shared = ShowerActivityManager()

    private var activity: Activity<ShowerActivityAttributes>?
    /// 本地记录的最后状态（兼容 iOS 16.x 的 API 差异，避免读 activity.content）
    private var lastState: ShowerActivityAttributes.ContentState?

    private var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    // MARK: - 启动 / 更新

    func startIfNeeded(emoji: String, deviceName: String, startedAt: Date,
                       autoCloseDeadline: Date?, feeText: String? = nil) {
        guard enabled, Prefs.liveActivityEnabled else { return }
        // ⚠️ 初始状态就要带上预估扣费：否则 App 一进后台 tick 停了，
        // 岛会永远停在「开始时间」那一行（之前就是这个 bug）
        let state = ShowerActivityAttributes.ContentState(
            startedAt: startedAt,
            autoCloseDeadline: autoCloseDeadline,
            finishedText: nil,
            feeText: feeText
        )
        if let existing = activity {
            update(existing, state: state)
            return
        }
        let attributes = ShowerActivityAttributes(deviceName: deviceName, emoji: emoji)
        do {
            activity = try Activity.request(
                attributes: attributes,
                content: .init(state: state, staleDate: nil)
            )
            lastState = state
            AppLog.shared.i("实时活动已启动：\(deviceName)")
        } catch {
            AppLog.shared.w("实时活动启动失败：\(error.localizedDescription)")
        }
    }

    /// 预估扣费刷新（App 每 5 秒推一次；文案没变就不打扰系统）
    func updateFee(_ text: String?) {
        guard enabled, let activity, var state = lastState else { return }
        guard state.feeText != text else { return }
        state.feeText = text
        update(activity, state: state)
    }

    /// 进入结算流程：状态提示改为「正在结算…」
    func markSettling() {
        guard let activity else { return }
        guard var state = lastState else { return }
        state.finishedText = "正在结算…"
        update(activity, state: state)
    }

    // MARK: - 收尾

    /// 结算完成：带消费文案在锁屏/灵动岛停留 4 秒后自动消失
    func finish(consumedText: String?) {
        guard let activity else { return }
        self.activity = nil
        var state = lastState ?? ShowerActivityAttributes.ContentState(
            startedAt: Date(), autoCloseDeadline: nil, finishedText: nil
        )
        state.finishedText = consumedText ?? "订单已完成"
        state.autoCloseDeadline = nil
        let finalActivity = activity
        Task {
            await finalActivity.end(
                .init(state: state, staleDate: nil),
                dismissalPolicy: .after(Date().addingTimeInterval(4))
            )
        }
    }

    /// 兜底清理：立即结束当前实时活动
    func endAll() {
        if let activity {
            self.activity = nil
            Task { await activity.end(dismissalPolicy: .immediate) }
        }
    }

    /// 启动时清理孤儿活动
    func endOrphansAtLaunch() {
        for act in Activity<ShowerActivityAttributes>.activities {
            Task { await act.end(dismissalPolicy: .immediate) }
        }
    }

    // MARK: - 私有

    private func update(_ activity: Activity<ShowerActivityAttributes>, state: ShowerActivityAttributes.ContentState) {
        guard enabled else { return }
        lastState = state
        Task {
            await activity.update(.init(state: state, staleDate: nil))
        }
    }
}
