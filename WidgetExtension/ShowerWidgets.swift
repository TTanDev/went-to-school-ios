import SwiftUI
import WidgetKit
import AppIntents
import os
#if !LINYU_WIDGET_EXTENSION
import UIKit
#endif

// MARK: - 洗刷刷小组件配置与交互（上了个学自研浅/深色自适应风格）

enum WidgetSlot: String, AppEnum {
    case one = "1", two = "2", three = "3", four = "4"
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "独立设置"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .one: "设置一", .two: "设置二", .three: "设置三", .four: "设置四"
    ]
}

@available(iOS 17.0, *)
struct ShowerWidgetConfig: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "洗刷刷小组件"
    static var description = IntentDescription("不同位置可分别选择设备与显示页")
    @Parameter(title: "独立设置", default: .one) var slot: WidgetSlot
}

struct WidgetPageIntent: AppIntent {
    static var title: LocalizedStringResource = "切换小组件页面"
    @Parameter(title: "设置") var slot: String
    @Parameter(title: "页面") var page: Int
    init() {}
    init(slot: String, page: Int) { self.slot = slot; self.page = page }
    func perform() async throws -> some IntentResult {
        let snapshot = WidgetSharedStore.read()
        var value = WidgetSharedStore.selection(slot, owner: snapshot.owner)
        let target = min(2, max(0, page))
        guard value.owner != snapshot.owner || value.tab != target else { return .result() }
        value.owner = snapshot.owner
        value.tab = target
        WidgetSharedStore.select(value, slot: slot)
        return .result()
    }
}

struct WidgetPickIntent: AppIntent {
    static var title: LocalizedStringResource = "选用设备"
    @Parameter(title: "设置") var slot: String
    @Parameter(title: "设备") var sn: String
    @Parameter(title: "身份") var token: String
    init() {}
    init(slot: String, sn: String, token: String) { self.slot = slot; self.sn = sn; self.token = token }
    func perform() async throws -> some IntentResult {
        let snapshot = WidgetSharedStore.read()
        guard snapshot.token == token, !snapshot.owner.isEmpty, let device = snapshot.selected(sn) else { return .result() }
        WidgetSharedStore.select(.init(owner: snapshot.owner, device: device.id, tab: 0), slot: slot)
        return .result()
    }
}

struct ShowerWidgetEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
    var slot: String
    var selection: WidgetSharedStore.Selection
}

@available(iOS 17.0, *)
struct ShowerWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ShowerWidgetEntry { previewEntry() }

    func snapshot(for configuration: ShowerWidgetConfig, in context: Context) async -> ShowerWidgetEntry {
        // 小组件画廊预览时一律展示通用占位（1-101），绝不暴露真实宿舍号
        if context.isPreview { return previewEntry() }
        return liveEntry(configuration.slot.rawValue)
    }

    func timeline(for configuration: ShowerWidgetConfig, in context: Context) async -> Timeline<ShowerWidgetEntry> {
        let current = liveEntry(configuration.slot.rawValue)
        var entries = [current]
        if current.snapshot.busy {
            var settled = current
            settled.date = Date().addingTimeInterval(31)
            entries.append(settled)
        }
        return Timeline(entries: entries, policy: .after(Date().addingTimeInterval(900)))
    }

    private func liveEntry(_ slot: String) -> ShowerWidgetEntry {
        let snapshot = WidgetSharedStore.read()
        let selection = WidgetSharedStore.selection(slot, owner: snapshot.owner)
        return ShowerWidgetEntry(date: Date(), snapshot: snapshot, slot: slot, selection: selection)
    }

    private func previewEntry() -> ShowerWidgetEntry {
        let sampleDevice = WidgetDevice(
            id: "PREVIEW",
            name: "1-101 卫生间热水器",
            detail: "卫生间热水器",
            emoji: "🚿",
            rssi: -52,
            running: false,
            occupied: false,
            lastConsume: 1.80
        )
        let sampleBill = WidgetBill(
            name: "1-101 卫生间热水器",
            emoji: "🚿",
            time: "12-13 20:15",
            money: "¥ 1.80",
            deviceSN: "PREVIEW",
            detail: "卫生间热水器",
            amount: 1.80
        )
        let snap = WidgetSnapshot(
            owner: "preview",
            token: "preview",
            date: Date(),
            lastDevice: "PREVIEW",
            devices: [sampleDevice],
            nearbyIDs: ["PREVIEW"],
            bills: [sampleBill],
            balance: "¥ 24.50",
            balanceTitle: "趣智校园余额",
            busy: false
        )
        return ShowerWidgetEntry(
            date: Date(),
            snapshot: snap,
            slot: "1",
            selection: .init(owner: "preview", device: "PREVIEW", tab: 0)
        )
    }
}

// MARK: - 视觉风格与组件视图

private struct WtsShowerWidgetView: View {
    @Environment(\.colorScheme) private var scheme
    let entry: ShowerWidgetEntry
    let isWide: Bool

    private var snap: WidgetSnapshot { entry.snapshot }
    private var isLoggedIn: Bool { !snap.owner.isEmpty }
    private var device: WidgetDevice? { snap.displayedDevice(entry.selection.device) }
    private var nearbyDevices: [WidgetDevice] {
        let ids = Set(snap.nearbyIDs)
        return snap.devices.filter { ids.contains($0.id) }
    }
    private var tab: Int { isWide ? min(2, max(0, entry.selection.tab)) : 0 }
    private var accentBlue: Color { Color(red: 31/255, green: 106/255, blue: 242/255) }

    private var widgetKind: WtsWidgetKind { isWide ? .showerMulti : .showerCompact }
    private var customText: Color? { WidgetStyleStore.textColor(for: widgetKind) }
    private var primaryText: Color { customText ?? .primary }
    private var secondaryText: Color { customText?.opacity(0.78) ?? .secondary }

    private var cardSurface: Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)
    }
    private var cardBorder: Color {
        scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.06)
    }
    private var bgGradient: LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [Color(red: 18/255, green: 24/255, blue: 38/255), Color(red: 13/255, green: 18/255, blue: 28/255)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [Color(red: 244/255, green: 248/255, blue: 255/255), Color(red: 235/255, green: 242/255, blue: 252/255)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func commandURL(_ kind: WidgetCommandKind, deviceId: String = "") -> URL? {
        var c = URLComponents()
        c.scheme = "wenttoschool-widget"
        c.host = "command"
        c.queryItems = [
            .init(name: "kind", value: kind.rawValue),
            .init(name: "device", value: deviceId),
            .init(name: "owner", value: snap.owner),
            .init(name: "token", value: snap.token),
            .init(name: "slot", value: entry.slot)
        ]
        return c.url
    }

    private var statusInfo: (text: String, color: Color) {
        if snap.busy { return ("同步中", .orange) }
        guard let d = device else { return ("待绑定", .secondary) }
        if d.running { return ("使用中", accentBlue) }
        if d.occupied { return ("占用中", .orange) }
        return ("空闲", Color(red: 34/255, green: 197/255, blue: 94/255))
    }

    private var lastConsumeText: String {
        guard let d = device else { return snap.balance }
        let amt = WidgetDisplayPolicy.lastConsume(cached: d.lastConsume, device: d, bills: snap.bills)
        if amt > 0 { return String(format: "¥ %.2f", amt) }
        return snap.bills.first?.money ?? "¥ --"
    }

    private func shortDeviceName(_ raw: String) -> String {
        if let idx = raw.range(of: "）", options: .backwards) {
            let tail = String(raw[idx.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !tail.isEmpty { return tail }
        }
        return raw
    }

    var body: some View {
        Group {
            if !isLoggedIn {
                unauthenticatedView
            } else if isWide {
                wideBody
            } else {
                compactBody
            }
        }
        .foregroundStyle(primaryText)
        .containerBackground(for: .widget) {
            WidgetCustomBackgroundView(kind: widgetKind) { bgGradient }
        }
    }

    private var unauthenticatedView: some View {
        VStack(spacing: 8) {
            Image(systemName: "drop.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(accentBlue)
            Text("洗刷刷")
                .font(.system(size: 14, weight: .bold))
            Text("打开 App 登录趣智校园")
                .font(.system(size: 11))
                .foregroundStyle(secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(URL(string: "wenttoschool-widget://life"))
    }

    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusInfo.color)
                    .frame(width: 7, height: 7)
                Text(device.map { shortDeviceName($0.name) } ?? "洗刷刷")
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(statusInfo.text)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(statusInfo.color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusInfo.color.opacity(0.14), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(device != nil ? "上次消费" : snap.balanceTitle)
                    .font(.system(size: 10))
                    .foregroundStyle(secondaryText)
                Text(lastConsumeText)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.75))

            actionButton(compact: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(URL(string: "wenttoschool-widget://shower-devices"))
    }

    private var wideBody: some View {
        HStack(spacing: 10) {
            VStack(spacing: 6) {
                tabButton(icon: "drop.fill", target: 0)
                tabButton(icon: "yensign.circle.fill", target: 1)
                tabButton(icon: "list.bullet.rectangle.portrait", target: 2)
            }
            .frame(width: 34)

            Group {
                if tab == 0 {
                    wideDeviceTab
                } else if tab == 1 {
                    wideBalanceTab
                } else {
                    wideBillsTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tabButton(icon: String, target: Int) -> some View {
        let active = tab == target
        return Button(intent: WidgetPageIntent(slot: entry.slot, page: target)) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? .white : .secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(active ? accentBlue : cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var wideDeviceTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusInfo.color)
                    .frame(width: 7, height: 7)
                Text(device?.name ?? "未绑定热水器")
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(statusInfo.text)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(statusInfo.color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(statusInfo.color.opacity(0.14), in: Capsule())
            }

            HStack(spacing: 8) {
                VStack(alignment: .center, spacing: 4) {
                    Text(device?.detail.isEmpty == false ? "\(device!.detail) · 上次消费" : (device != nil ? "上次消费" : snap.balanceTitle))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                    Text(lastConsumeText)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.75))

                actionButton(compact: false)
                    .frame(width: 68)
            }
        }
        .widgetURL(URL(string: "wenttoschool-widget://shower-devices"))
    }

    private var wideBalanceTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("我的余额")
                    .font(.system(size: 12, weight: .bold))
                Spacer()
                Text(WidgetDisplayPolicy.syncedAgo(snap.date, now: entry.date))
                    .font(.system(size: 10))
                    .foregroundStyle(secondaryText)
            }

            VStack(alignment: .center, spacing: 4) {
                Text(snap.balanceTitle.isEmpty ? "趣智校园余额" : snap.balanceTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondaryText)
                Text(snap.balance.isEmpty ? "¥ —" : snap.balance)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                HStack(spacing: 3) {
                    Text("点击查看洗刷刷详情")
                        .font(.system(size: 10))
                        .foregroundStyle(secondaryText)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(accentBlue)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.75))
            .widgetURL(URL(string: "wenttoschool-widget://shower-devices"))
        }
    }

    private var wideBillsTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("近期账单")
                .font(.system(size: 12, weight: .bold))
            if snap.bills.isEmpty {
                Spacer()
                Text("暂无消费记录")
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                VStack(spacing: 5) {
                    ForEach(Array(snap.bills.prefix(3).enumerated()), id: \.offset) { _, bill in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(bill.name.trimmingCharacters(in: CharacterSet(charactersIn: "-—· ")))
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.head)
                                Text(String(bill.time.prefix(16)))
                                    .font(.system(size: 9))
                                    .foregroundStyle(secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text(bill.money)
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(cardSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
        .widgetURL(URL(string: "wenttoschool-widget://shower-bills"))
    }

    @ViewBuilder
    private func actionButton(compact: Bool) -> some View {
        let isStopping = device?.running == true
        let cmd: WidgetCommandKind = isStopping ? .stop : .start
        let bg = isStopping ? Color.red.opacity(0.16) : accentBlue
        let fg: Color = isStopping ? .red : .white

        if let d = device {
            Link(destination: WidgetCommand.url(cmd, snapshot: snap, device: d)) {
                HStack(spacing: 4) {
                    Image(systemName: isStopping ? "stop.fill" : "power")
                        .font(.system(size: compact ? 13 : 17, weight: .bold))
                    if compact {
                        Text(isStopping ? "关阀" : "开阀")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .foregroundStyle(fg)
                .frame(maxWidth: .infinity, maxHeight: compact ? 32 : .infinity)
                .background(bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        } else {
            Link(destination: URL(string: "wenttoschool-widget://shower-devices")!) {
                HStack(spacing: 4) {
                    Image(systemName: "drop.fill")
                        .font(.system(size: 12, weight: .semibold))
                    if compact {
                        Text("去使用")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .foregroundStyle(accentBlue)
                .frame(maxWidth: .infinity, maxHeight: compact ? 32 : .infinity)
                .background(accentBlue.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}

@available(iOS 17.0, *)
struct ShowerCompactWidget: Widget {
    let kind = "WtsShowerCompact"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: ShowerWidgetConfig.self, provider: ShowerWidgetProvider()) {
            WtsShowerWidgetView(entry: $0, isWide: false)
        }
        .configurationDisplayName("洗刷刷 · 设备")
        .description("查看热水器状态、上次消费与快捷开/关阀")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

@available(iOS 17.0, *)
struct ShowerMultiWidget: Widget {
    let kind = "WtsShowerMulti"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: ShowerWidgetConfig.self, provider: ShowerWidgetProvider()) {
            WtsShowerWidgetView(entry: $0, isWide: true)
        }
        .configurationDisplayName("洗刷刷 · 多功能")
        .description("设备控制、我的余额与近期账单三页切换")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

#if LINYU_WIDGET_EXTENSION

// MARK: - 洗澡实时活动（灵动岛 + 锁屏）

@available(iOS 16.2, *)
struct ShowerLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShowerActivityAttributes.self) { context in
            ShowerActivityViews.lockScreen(
                emoji: context.attributes.emoji,
                deviceName: context.attributes.deviceName,
                state: context.state
            )
            .widgetURL(URL(string: "wenttoschool-widget://shower"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom, priority: 1) {
                    ShowerIslandExpandedView(
                        emoji: context.attributes.emoji,
                        deviceName: context.attributes.deviceName,
                        state: context.state
                    )
                }
            } compactLeading: {
                ShowerActivityViews.islandCompactLeading(emoji: context.attributes.emoji)
            } compactTrailing: {
                ShowerActivityViews.islandCompactTrailing(state: context.state)
            } minimal: {
                ShowerActivityViews.islandMinimal(state: context.state)
            }
            .widgetURL(URL(string: "wenttoschool-widget://shower"))
            .contentMargins(.horizontal, 18, for: .expanded)
        }
    }
}

@main struct WentToSchoolWidgets: WidgetBundle {
    var body: some Widget {
        KcbWidget()
        KcbMediumWidget()
        ElectricityWidget()
        ShowerCompactWidget()
        ShowerMultiWidget()
        ShowerLiveActivityWidget()
    }
}
#endif
