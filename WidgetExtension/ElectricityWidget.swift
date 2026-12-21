import SwiftUI
import WidgetKit

// MARK: - 宿舍电费 2×2 小组件（仅免登录查询模式，每天 00:00 / 06:00 / 12:00 / 18:00 定时刷新）

struct ElectricityWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: ElectricityWidgetSnapshot
}

struct ElectricityWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> ElectricityWidgetEntry {
        ElectricityWidgetEntry(date: Date(), snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (ElectricityWidgetEntry) -> Void) {
        if context.isPreview {
            completion(ElectricityWidgetEntry(date: Date(), snapshot: .preview))
            return
        }
        completion(ElectricityWidgetEntry(date: Date(), snapshot: ElectricityWidgetStore.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ElectricityWidgetEntry>) -> Void) {
        Task {
            let now = Date()
            let nextRefresh = ElectricityWidgetStore.nextSixHourBoundary(after: now)
            var snap = ElectricityWidgetStore.read()

            // 仅免登录查询模式且已配置宿舍号时执行定时刷新；若主 App 正在刷新或 15 分钟内刚成功过则跳过
            if snap.isPublicMode {
                let room = snap.roomNo.trimmingCharacters(in: .whitespacesAndNewlines)
                let inCooldown = (snap.quotaCooldownUntil ?? .distantPast) > now
                let recentlyFresh = snap.updatedAt.map { now.timeIntervalSince($0) < 15 * 60 } ?? false
                let inFlight = ElectricityWidgetStore.isRefreshInFlight(for: room, now: now)
                if !room.isEmpty && !inCooldown && !recentlyFresh && !inFlight {
                    ElectricityWidgetStore.beginRefreshLease(for: room)
                    defer { ElectricityWidgetStore.endRefreshLease() }
                    do {
                        let res = try await PublicElectricityClient.query(
                            room: room,
                            fresh: false,
                            preferredBase: snap.publicBaseURL
                        )
                        let newVal = res.reading.numericValue
                        let prevVal = (snap.roomNo == room) ? snap.value : nil
                        snap.remainingText = res.reading.remainingText
                        snap.previousValue = prevVal
                        snap.value = newVal
                        snap.updatedAt = res.reading.updatedAt
                        snap.publicBaseURL = res.baseURL
                        snap.errorMessage = nil
                        ElectricityWidgetStore.write(snap)
                        if let v = newVal, v.isFinite {
                            ElectricityWidgetStore.appendPendingRecord(
                                roomNo: room,
                                value: v,
                                recordedAt: res.reading.updatedAt
                            )
                        }
                    } catch let err as PublicQueryError {
                        if err.retryAfterSeconds > 0 {
                            snap.quotaCooldownUntil = now.addingTimeInterval(TimeInterval(err.retryAfterSeconds))
                            ElectricityWidgetStore.write(snap)
                        }
                        if snap.remainingText == nil {
                            snap.errorMessage = err.message
                        }
                    } catch {
                        if snap.remainingText == nil {
                            snap.errorMessage = "暂时无法获取电量"
                        }
                    }
                }
            }

            let entry = ElectricityWidgetEntry(date: now, snapshot: snap)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }
}

struct ElectricityWidgetView: View {
    @Environment(\.colorScheme) private var scheme
    let entry: ElectricityWidgetEntry

    private var snap: ElectricityWidgetSnapshot { entry.snapshot }
    private var accent: Color { .orange }
    private var customText: Color? { WidgetStyleStore.textColor(for: .electricity) }
    private var primaryText: Color { customText ?? .primary }
    private var secondaryText: Color { customText?.opacity(0.78) ?? .secondary }

    private var bgGradient: LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [Color(red: 36/255, green: 26/255, blue: 18/255), Color(red: 22/255, green: 18/255, blue: 15/255)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        return LinearGradient(
            colors: [Color(red: 255/255, green: 249/255, blue: 240/255), Color(red: 255/255, green: 241/255, blue: 224/255)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(0.18))
                        .frame(width: 24, height: 24)
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(accent)
                }
                Text("宿舍电费")
                    .font(.system(size: 13, weight: .bold))
                Spacer(minLength: 0)
            }

            if !snap.isPublicMode {
                Spacer(minLength: 0)
                Text("请切换至免登录查询模式以使用电费小组件")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else if snap.roomNo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Spacer(minLength: 0)
                Text("请先在 App 内设置宿舍号（如 1-101）")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else {
                Text("宿舍 \(snap.roomNo)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)

                Spacer(minLength: 0)

                Text(snap.remainingText ?? "-- 度")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .frame(maxWidth: .infinity, alignment: .center)

                Spacer(minLength: 0)

                HStack(spacing: 4) {
                    if snap.remainingText != nil {
                        Text(snap.deltaText ?? "±0.00度")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(customText ?? accent)
                    }
                    Spacer(minLength: 0)
                    if let ts = snap.updatedAt {
                        Text(timeLabel(ts))
                            .font(.system(size: 10))
                            .foregroundStyle(secondaryText)
                    } else if let err = snap.errorMessage {
                        Text(err)
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                }
            }
        }
        .foregroundStyle(primaryText)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            WidgetCustomBackgroundView(kind: .electricity) { bgGradient }
        }
        .widgetURL(URL(string: "wenttoschool-widget://life#electricity"))
    }

    private func timeLabel(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "M/d HH:mm"
        return f.string(from: date)
    }
}

struct ElectricityWidget: Widget {
    let kind = "WtsElectricity"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ElectricityWidgetProvider()) { entry in
            ElectricityWidgetView(entry: entry)
        }
        .configurationDisplayName("宿舍电费")
        .description("每天 0/6/12/18 点自动刷新宿舍剩余电量（仅免登录模式）")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}
