import ActivityKit
import Foundation

/// 洗澡实时活动 —— App 端与小组件端共用的模型（编译进两个 target）。
///
/// ## 设计要点
///
/// - **已用水时长不用 App 推送**：`startedAt` 放进 ContentState，
///   小组件用 `Text(date, style: .timer)` 让**系统自走秒**，
///   App 退后台/被杀都不会停摆，也省掉高频更新
/// - **闲置倒计时同理**：`autoCloseDeadline` 由系统倒计时渲染
#if canImport(ActivityKit)
@available(iOS 16.2, *)
struct ShowerActivityAttributes: ActivityAttributes {
    typealias ContentState = ShowerActivityContentState

    /// 设备名（静态，开阀时确定）
    var deviceName: String
    /// 设备 emoji（静态）
    var emoji: String

    struct ShowerActivityContentState: Codable & Hashable {
        /// 开阀时间 —— 系统自走秒的起点
        var startedAt: Date
        /// 闲置自动关阀截止时间（nil = 服务端未配置）
        var autoCloseDeadline: Date?
        /// 收尾文案（结算完成后短暂展示，nil = 使用中）
        var finishedText: String?
        /// 预估扣费文案（如 `≈¥0.42`），nil = 没有历史样本
        var feeText: String? = nil
    }
}
#endif
