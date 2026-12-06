import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

#if canImport(ActivityKit)

/// 洗澡实时活动的布局代码（锁屏 / 灵动岛四种形态）。
///
/// ## 展开态的结构依据（Apple 官方 API 语义）
///
/// 1. `DynamicIslandExpandedRegion(_:priority:content:)` 的 `priority`：
///    官方文档明确「系统会把**优先级最高**的区域渲染为灵动岛的**完整宽度**」。
///    默认 `leading`/`trailing` 各占一半空间且内容只按自身尺寸占位，
///    无法保证左右两端共线 —— 所以这里不用它们。
/// 2. `DynamicIsland.contentMargins(_:_:for: .expanded)`：
///    边距在**岛层面按模式**统一设置，左右同源，因此天然对称，
///    不受区域内容宽度影响。
///
/// 结论：展开态 = **单个全宽 bottom 区**，内部两行共用同一个盒子，
/// 右缘由同一个 `Spacer` 推齐，左右留白由 `contentMargins` 保证相等。
@available(iOS 16.2, *)
enum ShowerActivityViews {

    // MARK: - 锁屏卡片

    @ViewBuilder
    static func lockScreen(emoji: String, deviceName: String,
                           state: ShowerActivityAttributes.ContentState) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(emoji)
                .font(.system(size: 22))

            VStack(alignment: .leading, spacing: 5) {
                Text(deviceName)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                lockScreenStatus(state)
            }

            Spacer(minLength: 10)

            VStack(alignment: .trailing, spacing: 2) {
                elapsed(state)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("已用水时长")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .lyActivityContainerBackground()
    }

    // MARK: - 灵动岛 · compact

    @ViewBuilder
    static func islandCompactLeading(emoji: String) -> some View {
        Text(emoji)
            .font(.system(size: 13))
    }

    @ViewBuilder
    static func islandCompactTrailing(state: ShowerActivityAttributes.ContentState) -> some View {
        Group {
            if state.finishedText != nil {
                Text("✓")
            } else {
                Text(state.startedAt, style: .timer)
                    .monospacedDigit()
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: 46, alignment: .trailing)
    }

    // MARK: - 灵动岛 · minimal

    @ViewBuilder
    static func islandMinimal(state: ShowerActivityAttributes.ContentState) -> some View {
        Group {
            if state.finishedText != nil {
                Text("✓")
            } else {
                Text(state.startedAt, style: .timer)
                    .monospacedDigit()
            }
        }
        .font(.system(size: 12, weight: .bold))
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(maxWidth: 22, alignment: .trailing)
    }

    // MARK: - 私有

    @ViewBuilder
    private static func elapsed(_ state: ShowerActivityAttributes.ContentState) -> some View {
        if let finished = state.finishedText {
            Text(finished)
        } else {
            Text(state.startedAt, style: .timer)
        }
    }

    @ViewBuilder
    private static func lockScreenStatus(_ state: ShowerActivityAttributes.ContentState) -> some View {
        if let finished = state.finishedText {
            Text(finished)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if let deadline = state.autoCloseDeadline {
            HStack(spacing: 4) {
                Image(systemName: "drop.fill").font(.system(size: 10))
                Text("闲置关阀")
                Text(deadline, style: .timer)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
        } else {
            HStack(spacing: 5) {
                Circle().frame(width: 6, height: 6)
                Text("使用中")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }
}

// MARK: - 展开态（全宽单区）
//
// 结构（两行同宽，右缘共线）：
// ```
// 🚿 103房                      1:56
// ● 使用中 · 12:52 开始   💧闲置关阀 1:03
// ```
// 只依赖三件事：全宽区域（priority: 1）、岛层面统一边距、行内 Spacer。
// 不写任何固定宽度 / GeometryReader / 区域级 contentMargins 覆盖。

@available(iOS 16.2, *)
struct ShowerIslandExpandedView: View {
    let emoji: String
    let deviceName: String
    let state: ShowerActivityAttributes.ContentState

    /// 展开态内容宽度：HIG 里岛宽 = 屏宽 − 22，再留单侧 25pt 空白 ⇒ 屏宽 − 72
    private var contentWidth: CGFloat { max(240, UIScreen.main.bounds.width - 72) }

    private let columnGap: CGFloat = 10
    /// 双行布局（有倒计时）的右列宽
    private let rightColumnWidth: CGFloat = 104
    private var leftColumnWidth: CGFloat { max(120, contentWidth - rightColumnWidth - columnGap) }

    /// 房间段：真机设备名是「学生宿舍 公寓楼7栋（1号卫生间）103房」，
    /// 只取最后一个全角右括号之后的部分，保证单行放得下
    private var shortName: String {
        if let range = deviceName.range(of: "）", options: .backwards) {
            let tail = String(deviceName[range.upperBound...])
                .trimmingCharacters(in: .whitespaces)
            if !tail.isEmpty { return tail }
        }
        return deviceName
    }

    /// 是否展示闲置关阀：没有截止时间、已过期、或已结算都不展示。
    ///
    /// 实测（真机日志）：服务端下发的 `autoDisConTime` 只有 6（按秒解释 ⇒ 6 秒后归零），
    /// 且 BLE 通道下这个值不驱动任何真实关阀（`usesAppAutoClose` 仅 cloud 为真），
    /// 所以在真机上它几乎永远不可见 —— 不可见时就把这块空间让给时间，而不是留一个空位。
    private var showsCountdown: Bool {
        guard state.finishedText == nil, let deadline = state.autoCloseDeadline else { return false }
        return deadline.timeIntervalSinceNow > 0
    }

    var body: some View {
        Group {
            if showsCountdown {
                countdownLayout
            } else {
                balancedLayout
            }
        }
        .frame(width: contentWidth)
    }

    // MARK: 有倒计时：两行两列（左列信息 / 右列时间与倒计时）

    private var countdownLayout: some View {
        VStack(spacing: 6) {
            row { nameLine } trailing: { timerText }
            row { statusLine } trailing: { countdownLine }
        }
        .frame(width: contentWidth)
    }

    // MARK: 无倒计时：左列两行信息 + 计时器在右半区居中（水平 + 垂直）

    private var balancedLayout: some View {
        // 回到已验证有效的两列固定宽度结构：
        // 左列 207（信息）+ 间隔 10 + 右列 104（时间，右对齐）。
        // HStack 默认 .center 对齐 ⇒ 计时器相对左列两行**垂直居中**。
        // offset 仅影响绘制，用来抵消 `.timer` 文本自带的尾部预留（约一个字宽），
        // 把数字墨迹推到块右缘附近（块右缘距岛缘 25pt，与左侧对称）。
        HStack(spacing: columnGap) {
            VStack(alignment: .leading, spacing: 6) {
                nameLine
                statusLine
            }
            .frame(width: leftColumnWidth, alignment: .leading)

            timerText
                .frame(width: rightColumnWidth, alignment: .trailing)
                .offset(x: 24)
        }
        .frame(width: contentWidth, alignment: .leading)
    }

    // MARK: 组件

    private var nameLine: some View {
        HStack(spacing: 6) {
            Text(emoji)
                .font(.system(size: 15))
            Text(shortName)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder
    private var timerText: some View {
        if let finished = state.finishedText {
            Text(finished)
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        } else {
            Text(state.startedAt, style: .timer)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if let finished = state.finishedText {
            Text(finished)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } else {
            HStack(spacing: 5) {
                Circle()
                    .fill(.green)
                    .frame(width: 6, height: 6)
                Text("使用中")
                    .font(.system(size: 12, weight: .medium))
                Text("·")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if let fee = state.feeText {
                    // 预估扣费：由最近 30 天账单反推，App 每 5 秒推一次
                    Text(fee)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else {
                    Text("\(state.startedAt, style: .time) 开始")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
    }

    @ViewBuilder
    private var countdownLine: some View {
        if let deadline = state.autoCloseDeadline {
            HStack(spacing: 4) {
                Image(systemName: "drop.fill")
                    .font(.system(size: 10))
                Text("闲置关阀")
                Text(deadline, style: .timer)
                    .monospacedDigit()
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }

    /// 一行 = 左列（固定宽、左对齐）+ 右列（固定宽、右对齐）
    @ViewBuilder
    private func row<L: View, T: View>(
        @ViewBuilder _ leading: () -> L,
        @ViewBuilder trailing: () -> T
    ) -> some View {
        HStack(spacing: columnGap) {
            leading()
                .frame(width: leftColumnWidth, alignment: .leading)
            trailing()
                .frame(width: rightColumnWidth, alignment: .trailing)
        }
        .frame(width: contentWidth, alignment: .leading)
    }
}

#endif

// MARK: - 容器背景

extension View {
    /// Live Activity 容器背景：iOS 17 起必须显式提供，16.x 由系统处理
    @ViewBuilder func lyActivityContainerBackground() -> some View {
        if #available(iOS 17.0, *) {
            containerBackground(for: .widget) { Color.black }
        } else {
            self
        }
    }
}
