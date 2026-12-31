import SwiftUI

enum LifeRoute: Hashable {
    case showerDevices
    case showerBills
    case grades
    case exams
    case emptyClassroom
    case historyTimetable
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
    @ObservedObject private var ecard = EcardStore.shared
    @Binding var path: NavigationPath
    @Binding var scrollAnchor: String?
    let scrollRevision: UUID
    let onResumeOrder: () -> Void

    @State private var showQuzhiLogin = false
    @State private var showEcardLogin = false
    @State private var ecardLoginInitialMode: EcardQueryMode?
    @State private var showRoomAlert = false
    @State private var roomDraft = ""
    @State private var trendEnabled = Prefs.trendEnabled
    @State private var trendExpanded = !Prefs.trendCollapsed
    @State private var ecardTrendExpanded = false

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
            ScrollViewReader { proxy in
                List {
                    washSection
                    electricitySection
                    academicSection
                }
                .listStyle(.insetGrouped)
                .contentMargins(.top, 8, for: .scrollContent)
                .listSectionSpacing(14)
                .onChange(of: scrollRevision) { _, _ in
                    scrollToPendingAnchor(using: proxy)
                }
                .onAppear {
                    scrollToPendingAnchor(using: proxy)
                }
            }
            .navigationTitle("生活")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Color.clear.frame(width: 1, height: 1)
                }
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarLeading) {
                        Text("生活")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(.primary)
                            .fixedSize()
                    }
                    .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarLeading) {
                        Text("生活")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(.primary)
                            .fixedSize()
                    }
                }
            }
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
                case .emptyClassroom:
                    EmptyClassroomView()
                case .historyTimetable:
                    HistoryTimetableView()
                }
            }
            .refreshable {
                if session.isLoggedIn {
                    await store.reload()
                    await deduct.load()
                }
                if (ecard.isLoggedIn || ecard.queryMode == .publicQuery) && !ecard.roomNo.isEmpty {
                    await ecard.refresh()
                }
                if model.hasCredential && model.grades != nil {
                    await model.refreshGrades()
                }
                if model.hasCredential && model.exams != nil {
                    await model.refreshExams()
                }
                AppToastCenter.shared.show("已刷新")
            }
            .sheet(isPresented: $showQuzhiLogin) {
                QuzhiLoginView()
            }
            .fullScreenCover(isPresented: $showEcardLogin) {
                EcardLoginView(initialMode: ecardLoginInitialMode)
            }
            .alert("设置宿舍号", isPresented: $showRoomAlert) {
                TextField("如 1-101", text: $roomDraft)
                Button("查询") {
                    let room = roomDraft
                    Task { await ecard.updateRoomAndQuery(room) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("请输入宿舍楼栋与房间号，例如 1-101")
            }
        }
        .onAppear {
            trendEnabled = Prefs.trendEnabled
        }
        .task(id: session.isLoggedIn) {
            guard session.isLoggedIn else { return }
            await store.loadIfNeeded(refreshBalances: false)
            await deduct.load()
        }
    }

    private func scrollToPendingAnchor(using proxy: ScrollViewProxy) {
        guard let anchor = scrollAnchor else { return }
        scrollAnchor = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.easeInOut(duration: 0.35)) {
                proxy.scrollTo(anchor, anchor: .center)
            }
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

    // MARK: - 宿舍电费（缴费一卡通 / 免登录公共查询）

    private var electricitySubtitle: String {
        let room = ecard.roomNo.isEmpty ? "尚未设置宿舍号" : "宿舍 \(ecard.roomNo)"
        return ecard.queryMode == .publicQuery ? "免登录查询 · \(room)" : room
    }

    private var needsPublicEndpoint: Bool {
        ecard.queryMode == .publicQuery && !ecard.publicEndpointReady
    }

    private var electricitySection: some View {
        Section {
            if ecard.queryMode == .publicQuery || ecard.isLoggedIn {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.orange.opacity(0.14))
                                .frame(width: 42, height: 42)
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.orange)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("宿舍电费")
                                .font(.headline)
                            Text(electricitySubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Button {
                            if ecard.roomNo.isEmpty {
                                roomDraft = ""
                                showRoomAlert = true
                            } else {
                                Task { await ecard.refresh(); AppToastCenter.shared.show("宿舍电费已刷新") }
                            }
                        } label: {
                            Group {
                                if ecard.loading {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.orange)
                                }
                            }
                            .frame(width: 34, height: 34)
                            .background(Color.orange.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(ecard.loading)
                        .accessibilityLabel("刷新电量")
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .bottom, spacing: 5) {
                            Text(ecard.reading?.remainingText ?? "-- 度")
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            if let delta = ecard.deltaText {
                                Text(delta)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let err = ecard.errorMessage {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.red)
                        } else if needsPublicEndpoint {
                            Button("请先在「缴费一卡通 → 免登录」获取查询接口") {
                                ecardLoginInitialMode = nil
                                showEcardLogin = true
                            }
                            .font(.caption)
                        } else if let updated = ecard.reading?.updatedAt {
                            Text("上次查询：\(updated.formatted(.dateTime.month().day().hour().minute()))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if ecard.roomNo.isEmpty {
                            Button("点击设置宿舍号（也可在「账号管理」切换）") {
                                roomDraft = ""
                                showRoomAlert = true
                            }
                            .font(.caption)
                        } else {
                            Text("点击右上角刷新按钮查询电量")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 6)
                .id("electricity")

                let roomHistory = ecard.history(for: ecard.roomNo)
                if !roomHistory.isEmpty {
                    DisclosureGroup(isExpanded: $ecardTrendExpanded) {
                        ElectricityTrendCard(records: roomHistory)
                            .padding(.vertical, 4)
                    } label: {
                        Label("电费趋势", systemImage: "chart.xyaxis.line")
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.orange.opacity(0.14))
                                .frame(width: 42, height: 42)
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("宿舍电费")
                                .font(.headline)
                            Text("直连学校缴费一卡通，随时查看宿舍剩余电量")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        ecardLoginInitialMode = .login
                        showEcardLogin = true
                    } label: {
                        Text("登录缴费一卡通系统")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(Color.orange, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 6)
                .id("electricity")
            }
        } header: {
            Text("宿舍电费")
        }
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

            NavigationLink(value: LifeRoute.emptyClassroom) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.green.opacity(0.14))
                            .frame(width: 38, height: 38)
                        Image(systemName: "building.2.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.green)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("查空教室")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("按校区、楼房、教室查看空闲节次")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 4)
            }

            NavigationLink(value: LifeRoute.historyTimetable) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.teal.opacity(0.14))
                            .frame(width: 38, height: 38)
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.teal)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("历史课表")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(model.hasCredential ? "查询以往学期课表" : "登录教务账号后可查询历史课表")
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
