import SwiftUI

enum LifeRoute: Hashable {
    case showerDevices
    case showerBills
    case grades
    case exams
}

/// 生活页：
/// - 突出展示「洗刷刷」大菜单（余额、消费趋势、使用中订单恢复，使用设备与具体账单放进二级页面）
/// - 同时提供「学业成绩」快捷总览入口
struct LifeView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @Environment(\.appColors) private var colors

    @ObservedObject var scanner: BLEScanner
    @ObservedObject var store: AppDataStore
    @ObservedObject var flow: ShowerFlow
    @ObservedObject var deduct: DeductService
    @Binding var path: NavigationPath
    let onResumeOrder: () -> Void

    @State private var showQuzhiLogin = false
    @State private var trendEnabled = Prefs.trendEnabled
    @State private var trendExpanded = !Prefs.trendCollapsed

    private var selectedBalance: Double? { BalanceEstimator.realBalance }
    private var canEstimate: Bool { !BalanceEstimator.hasRealBalance }
    private var estimate: Double? {
        guard canEstimate, store.balanceBillsLoaded, !Prefs.manualBalance.isEmpty else { return nil }
        return BalanceEstimator.estimate(store.balanceBills)
    }
    private var displayBalance: Double? { selectedBalance ?? estimate }
    private var balanceSource: String {
        if estimate != nil { return "仅通过初始金额和账单进行估算，并非真实余额" }
        return selectedBalance == nil ? "暂未获取到账户余额" : BalanceEstimator.sourceText
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                washSection
                academicSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("生活")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: LifeRoute.self) { route in
                switch route {
                case .showerDevices:
                    ShowerDevicesView(
                        scanner: scanner,
                        store: store,
                        flow: flow,
                        onResumeOrder: onResumeOrder
                    )
                case .showerBills:
                    ShowerBillsView(
                        store: store,
                        flow: flow,
                        deduct: deduct
                    )
                case .grades:
                    GradesView()
                case .exams:
                    ExamsView()
                }
            }
            .refreshable {
                if session.isLoggedIn {
                    await store.reload()
                    await deduct.load()
                }
                if model.hasCredential && model.grades != nil {
                    await model.refreshGrades()
                }
                if model.hasCredential && model.exams != nil {
                    await model.refreshExams()
                }
            }
            .sheet(isPresented: $showQuzhiLogin) {
                QuzhiLoginView()
            }
        }
        .onAppear {
            trendEnabled = Prefs.trendEnabled
        }
        .task(id: session.isLoggedIn) {
            guard session.isLoggedIn else { return }
            await store.loadIfNeeded()
            await deduct.load()
        }
    }

    // MARK: - 洗刷刷大菜单

    private var washSection: some View {
        Section {
            if session.isLoggedIn {
                // 使用中订单醒目恢复入口
                if !flow.restoredOrders.isEmpty {
                    ForEach(flow.restoredOrders, id: \.snCode) { record in
                        activeOrderBanner(record)
                    }
                }

                // 大卡片：余额 + 快捷入口（使用设备 / 具体账单）
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(colors.accent.opacity(0.14))
                                .frame(width: 42, height: 42)
                            Text("🚿")
                                .font(.system(size: 22))
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("洗刷刷")
                                .font(.headline)
                            Text(BalanceEstimator.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(displayBalance.map { "¥ \(MoneyFormat.format($0))" } ?? "¥ —")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(balanceSource)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 10) {
                        Button {
                            path.append(LifeRoute.showerDevices)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "drop.fill")
                                    .font(.subheadline.weight(.semibold))
                                Text("使用设备")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(colors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            path.append(LifeRoute.showerBills)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "list.bullet.rectangle.portrait")
                                    .font(.subheadline.weight(.semibold))
                                Text("消费账单")
                                    .font(.subheadline.weight(.semibold))
                                if !deduct.deductibleBills.isEmpty {
                                    Text("\(deduct.deductibleBills.count)")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.orange, in: Capsule())
                                }
                            }
                            .foregroundStyle(colors.accent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(colors.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)

                if trendEnabled {
                    DisclosureGroup(isExpanded: $trendExpanded) {
                        SpendingTrendCard(bills: store.bills, loading: store.loading && !store.loaded)
                            .padding(.vertical, 4)
                    } label: {
                        Label("消费趋势", systemImage: "chart.xyaxis.line")
                    }
                    .onChange(of: trendExpanded) { _, expanded in
                        Prefs.trendCollapsed = !expanded
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(colors.accent.opacity(0.14))
                                .frame(width: 42, height: 42)
                            Text("🚿")
                                .font(.system(size: 22))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("洗刷刷")
                                .font(.headline)
                            Text("校园热水控制、余额与消费趋势")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        showQuzhiLogin = true
                    } label: {
                        Text("登录趣智校园")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(colors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 6)
            }
        } header: {
            Text("校园洗浴")
        }
    }

    private func activeOrderBanner(_ record: ActiveOrderRecord) -> some View {
        HStack(spacing: 12) {
            Text(record.deviceEmoji.isEmpty ? "🚿" : record.deviceEmoji)
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.deviceName.isEmpty ? "热水器" : record.deviceName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("正在用水中，点击恢复控制")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Spacer()
            Button("恢复") {
                if flow.activeOrder?.snCode == record.snCode {
                    onResumeOrder()
                } else {
                    Task {
                        await flow.resume(record: record)
                        if flow.activeOrder?.snCode == record.snCode { onResumeOrder() }
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    // MARK: - 学业成绩

    private var academicSection: some View {
        Section("学业服务") {
            NavigationLink(value: LifeRoute.grades) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.indigo.opacity(0.14))
                            .frame(width: 38, height: 38)
                        Image(systemName: "graduationcap.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.indigo)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("学业成绩")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let summary = model.grades?.primarySummary {
                            Text(String(format: "绩点 %.2f · 加权 %.2f · 已获 %.1f 学分",
                                        summary.gpa, summary.weighted, summary.earnedCredits))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if model.hasCredential {
                            Text("点击查询入学以来全部学期成绩")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("登录教务账号后可查看各学期成绩与绩点")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            NavigationLink(value: LifeRoute.exams) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(0.14))
                            .frame(width: 38, height: 38)
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.orange)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("考试安排")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(examSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var examSubtitle: String {
        if let term = model.exams?.latestTerm {
            let now = Date()
            let upcoming = term.allEntriesSorted.filter { !$0.isFinished(at: now) }
            if let next = upcoming.first {
                let prefix = next.daysUntil(from: now).map { $0 == 0 ? "今天" : ($0 == 1 ? "明天" : "\($0)天后") } ?? "即将开考"
                return "\(prefix)：\(next.courseName)"
            }
            if !term.allEntriesSorted.isEmpty {
                return "\(term.termName) · 共 \(term.allEntriesSorted.count) 门（已结束）"
            }
            return "\(term.termName) · 暂无考试安排"
        }
        return model.hasCredential ? "点击查询最新学期考试时间与地点" : "登录教务账号后可查看考试安排"
    }
}
