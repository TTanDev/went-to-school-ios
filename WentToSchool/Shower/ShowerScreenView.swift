import SwiftUI

/// 用水页 —— 二开 v2：原生 List 版。
///
/// - 保留全部信息：设备/状态/位置、预扣金额、已用时长、闲置关阀倒计时、费率说明
/// - 结束按钮用原生破坏性行样式；返回（最小化，不结束用水）在导航栏左侧
/// - 计时文案仍由 ShowerFlow 每秒驱动（与灵动岛的系统计时互不影响）
struct ShowerScreenView: View {
    let emoji: String
    let statusText: String
    let location: String
    let remaining: String
    /// 预估扣费文案（nil = 没有历史样本，不显示该行）
    let estimatedFee: String?
    let elapsedSec: Int
    let autoDisConSec: Int
    let isStopping: Bool
    let onStop: () -> Void
    let onMinimize: () -> Void

    private var timeText: String {
        let m = elapsedSec / 60
        let s = elapsedSec % 60
        return m > 0 ? "\(m)分\(s)秒" : "\(s)秒"
    }

    private var countdownText: String {
        let m = autoDisConSec / 60
        let s = autoDisConSec % 60
        return m > 0 ? "\(m)分\(s)秒" : "\(s)秒"
    }

    /// 设备编号：取设备名最后一个全角括号之后的房间段。
    /// 之前用 suffix(6) 截断，会切在「）」中间显示出「）103」——bug 修复。
    private var deviceTag: String {
        let parts = location.components(separatedBy: "）")
        if parts.count > 1, let last = parts.last, !last.isEmpty { return last }
        return String(location.suffix(6))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Text(emoji)
                            .font(.system(size: 40))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(statusText)
                                .font(.system(size: 20, weight: .bold))
                            Text(location)
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("计费") {
                    LabeledContent("已预扣", value: "¥\(remaining)")
                        .font(.system(size: 15, weight: .semibold))
                    if let estimatedFee {
                        LabeledContent("预估扣费", value: estimatedFee)
                            .font(.system(size: 15, weight: .semibold))
                    }
                    LabeledContent("设备编号", value: deviceTag)
                }

                Section("用水时长") {
                    HStack {
                        Spacer()
                        Text(timeText)
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(.vertical, 6)

                    if autoDisConSec > 0 {
                        LabeledContent("闲置自动关闭") {
                            Text(countdownText)
                                .foregroundStyle(.orange)
                                .monospacedDigit()
                        }
                    }
                }

                Section {
                    Button {
                        onStop()
                    } label: {
                        HStack {
                            Spacer()
                            if isStopping {
                                ProgressView()
                                    .tint(.white)
                                Text("正在关闭…")
                            } else {
                                Text("结束用水")
                            }
                            Spacer()
                        }
                        .font(.system(size: 17, weight: .semibold))
                    }
                    .listRowBackground(Color.red)
                    .foregroundStyle(.white)
                    .disabled(isStopping)
                } footer: {
                    Text("结束后水阀立即关闭，费用以热水器显示为准。")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("使用中")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onMinimize()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .accessibilityLabel("返回首页（不结束用水）")
                }
            }
        }
    }
}
