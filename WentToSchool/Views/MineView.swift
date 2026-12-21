import SwiftUI
import UIKit
import PhotosUI
import WidgetKit

/// 「我的」Tab 内可由外部直达的二级/三级路由
enum MineDestination: Hashable {
    case detailedSettings
    case widgetSettings
}

/// 统一的「我的」页：
/// - 置顶「账号管理」二级页（教务系统账号与趣智校园账号）
/// - 课表与教务（刷新教务数据、本学期、上次更新）
/// - 更多（详细设置二级页、帮助与反馈二级页、版本二级页）
struct MineView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var presentation: UserPresentation
    @EnvironmentObject private var store: AppDataStore
    @ObservedObject private var updateMonitor = AppUpdateMonitor.shared

    @ObservedObject var flow: ShowerFlow
    @Binding var path: NavigationPath

    @State private var showJwxtLogin = false
    @State private var showResult = false
    @State private var resultMessage = ""
    @State private var refreshingAllAcademic = false
    @State private var showDiff = false
    @State private var pendingDiff: TimetableDiff?
    @State private var diffForSheet: TimetableDiff?

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.6.1"
    }

    private var accountSummaryText: String {
        let jwxt = model.hasCredential
            ? (model.timetable?.studentName.isEmpty == false ? model.timetable!.studentName : "已登录")
            : "未登录"
        let quzhi = session.isLoggedIn ? "已登录" : "未登录"
        return "教务：\(jwxt) · 趣智校园：\(quzhi)"
    }

    var body: some View {
        NavigationStack(path: $path) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let greeting = StudentGreeting.make(
                    studentName: model.timetable?.studentName,
                    date: context.date
                )
                List {
                    Section {
                        Text(greeting.text)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    accountEntrySection
                    if model.hasCredential || model.timetable != nil {
                        academicSection
                    }
                    moreSection
                }
                .listStyle(.insetGrouped)
                .contentMargins(.top, 8, for: .scrollContent)
                .listSectionSpacing(14)
                .navigationTitle("我的")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
            }
            .sheet(isPresented: $showJwxtLogin) { JwxtLoginView() }
            .alert("教务数据刷新结果", isPresented: $showResult) {
                Button("好", role: .cancel) {
                    if let diff = pendingDiff, !diff.isEmpty {
                        diffForSheet = diff
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(320))
                            showDiff = true
                        }
                    }
                    pendingDiff = nil
                }
            } message: {
                Text(resultMessage)
            }
            .sheet(isPresented: $showDiff) {
                if let diff = diffForSheet {
                    RefreshDiffSheet(diff: diff) { showDiff = false }
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
            }
            .onChange(of: showDiff) { _, presented in
                if presented {
                    model.markChangesRead()
                } else {
                    diffForSheet = nil
                }
            }
            .navigationDestination(for: MineDestination.self) { dest in
                switch dest {
                case .detailedSettings:
                    DetailedSettingsView()
                case .widgetSettings:
                    WidgetSettingsView()
                }
            }
        }
        .task(id: session.isLoggedIn) {
            if session.isLoggedIn {
                await store.loadProfileIfNeeded()
            }
        }
    }

    // MARK: - 置顶：账号管理入口

    private var accountEntrySection: some View {
        Section {
            NavigationLink {
                AccountManagementView(flow: flow)
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.accentColor.opacity(0.14))
                            .frame(width: 38, height: 38)
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("账号管理")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(accountSummaryText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 3)
            }
        }
    }

    // MARK: - 课表与教务

    private var academicSection: some View {
        Section("课表与教务") {
            refreshAllAcademicButton
            if let timetable = model.timetable {
                LabeledContent("本学期", value: "\(timetable.term) · \(timetable.totalWeeks) 周")
                lastUpdatedRow
            }
        }
    }

    private var refreshAllAcademicButton: some View {
        Button {
            Task { await refreshAllAcademic() }
        } label: {
            HStack {
                Label("刷新教务数据", systemImage: "arrow.clockwise")
                Spacer()
                if refreshingAllAcademic || model.busy || model.gradesBusy || model.examsBusy {
                    ProgressView()
                } else if model.silentRefreshing {
                    Text("正在后台更新")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .disabled(refreshingAllAcademic || model.isRefreshing || model.gradesBusy || model.examsBusy)
        .alignmentGuide(.listRowSeparatorLeading) { d in d[.leading] }
    }

    private func refreshAllAcademic() async {
        guard model.hasCredential else {
            showJwxtLogin = true
            return
        }
        guard !refreshingAllAcademic else { return }
        refreshingAllAcademic = true
        defer { refreshingAllAcademic = false }

        var lines: [String] = []

        // 1. 课表
        let hadUnread = model.unreadDiff.hasBaseline && !model.unreadDiff.isEmpty
        let outcome = await model.refresh()
        switch outcome {
        case .skipped:
            lines.append("课表：正在后台更新，本次已跳过")
            pendingDiff = nil
        case .failed:
            lines.append("课表：刷新失败（\(model.errorMessage ?? "未知错误")）")
            pendingDiff = nil
        case .success(let diff):
            if let diff, diff.hasBaseline {
                if diff.isEmpty {
                    lines.append("课表：已更新，当前无变化")
                } else if hadUnread {
                    lines.append("课表：已更新，有变化（含此前未读）")
                } else {
                    lines.append("课表：已更新，有变化")
                }
                pendingDiff = diff
            } else {
                lines.append("课表：已更新到最新课表")
                pendingDiff = nil
            }
        }

        // 2. 学业成绩
        let gradesOk = await model.refreshGrades()
        if gradesOk {
            lines.append("成绩：已更新（共 \(model.grades?.allCourses.count ?? 0) 门课程）")
        } else {
            lines.append("成绩：获取失败（\(model.gradesError ?? "未知错误")）")
        }

        // 3. 考试安排
        let examsOk = await model.refreshExams()
        if examsOk {
            let count = model.exams?.latestTerm?.allEntriesSorted.count ?? 0
            lines.append("考试：已更新（最新学期共 \(count) 门）")
        } else {
            lines.append("考试：获取失败（\(model.examsError ?? "未知错误")）")
        }

        resultMessage = lines.joined(separator: "\n")
        showResult = true
    }

    @ViewBuilder
    private var lastUpdatedRow: some View {
        if let timetable = model.timetable {
            if model.unreadDiff.hasBaseline, !model.unreadDiff.isEmpty {
                Button {
                    diffForSheet = model.unreadDiff
                    showDiff = true
                } label: {
                    LabeledContent {
                        HStack(spacing: 4) {
                            Text("\(model.unreadDiff.changes.count) 处变化")
                                .foregroundStyle(Color.accentColor)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor.opacity(0.6))
                        }
                    } label: {
                        Label("上次更新", systemImage: "arrow.clockwise.circle")
                            .foregroundStyle(.primary)
                    }
                }
            } else {
                LabeledContent("上次更新", value: timetable.updatedAt.formatted(
                    .dateTime.month().day().hour().minute()))
            }
        }
    }

    // MARK: - 更多

    private var moreSection: some View {
        Section("更多") {
            NavigationLink(value: MineDestination.detailedSettings) {
                Label("详细设置", systemImage: "gearshape")
            }

            NavigationLink {
                HelpFeedbackView(flow: flow)
            } label: {
                Label("帮助与反馈", systemImage: "questionmark.circle")
            }

            NavigationLink {
                VersionInfoView()
            } label: {
                LabeledContent {
                    HStack(spacing: 6) {
                        if updateMonitor.hasUpdate {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 8, height: 8)
                        }
                        Text("v\(appVersion)")
                            .foregroundStyle(.secondary)
                    }
                } label: {
                    Label("关于上了个学", systemImage: "info.circle")
                }
            }
        }
    }
}

// MARK: - 账号管理二级页

private struct AccountManagementView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var store: AppDataStore
    @ObservedObject private var ecard = EcardStore.shared

    @ObservedObject var flow: ShowerFlow

    @State private var showJwxtLogin = false
    @State private var showJwxtLogout = false
    @State private var showQuzhiLogin = false
    @State private var showQuzhiLogout = false
    @State private var showEcardLogin = false
    @State private var ecardLoginInitialMode: EcardQueryMode?
    @State private var showRoomAlert = false
    @State private var roomDraft = ""

    private var canLogoutQuzhi: Bool {
        flow.activeOrder == nil && flow.restoredOrders.isEmpty && !flow.controlBusy
    }

    var body: some View {
        List {
            jwxtAccountSection
            quzhiAccountSection
            ecardAccountSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("账号管理")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showJwxtLogin) { JwxtLoginView() }
        .sheet(isPresented: $showQuzhiLogin) { QuzhiLoginView() }
        .fullScreenCover(isPresented: $showEcardLogin) { EcardLoginView(initialMode: ecardLoginInitialMode) }
        .alert("修改宿舍号", isPresented: $showRoomAlert) {
            TextField("如 1-101", text: $roomDraft)
            Button("保存并查询") {
                let room = roomDraft
                Task { await ecard.updateRoomAndQuery(room) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请输入宿舍楼栋与房间号，例如 1-101")
        }
        .alert("退出教务账号", isPresented: $showJwxtLogout) {
            Button("退出", role: .destructive) { model.logout() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会同时清除本机保存的教务账号密码、课表、成绩和考试安排缓存")
        }
        .alert("退出趣智校园", isPresented: $showQuzhiLogout) {
            Button("退出登录", role: .destructive) {
                flow.reset()
                Session.shared.logout()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("确定退出趣智校园账号？")
        }
        .task(id: session.isLoggedIn) {
            if session.isLoggedIn {
                await store.loadProfileIfNeeded()
            }
        }
    }

    private var jwxtAccountSection: some View {
        Section("教务系统账号") {
            if model.hasCredential, let timetable = model.timetable {
                LabeledContent {
                    Text(timetable.studentNo)
                } label: {
                    Label(timetable.studentName.isEmpty ? (model.username ?? "") : timetable.studentName,
                          systemImage: "person.crop.circle")
                }
                if !timetable.className.isEmpty {
                    LabeledContent("班级", value: timetable.className)
                }
                Button("退出教务账号", role: .destructive) { showJwxtLogout = true }
            } else {
                Button {
                    showJwxtLogin = true
                } label: {
                    Label("登录教务账号", systemImage: "person.badge.key")
                }
            }
        }
    }

    private var quzhiAccountSection: some View {
        Section("趣智校园账号") {
            if session.isLoggedIn {
                if !store.profileLoaded {
                    ForEach(["姓名", "手机号", "学校"], id: \.self) { label in
                        HStack {
                            Text(label).foregroundStyle(.secondary)
                            Spacer()
                            Text("加载中...").foregroundStyle(.secondary)
                        }
                        .redacted(reason: .placeholder)
                    }
                } else {
                    if let name = store.accountInfo?.name, !name.isEmpty {
                        LabeledContent("姓名", value: name)
                    }
                    LabeledContent("手机号", value: session.telephone)
                    if !store.projectName.isEmpty {
                        LabeledContent("学校", value: store.projectName)
                    }
                    if let sid = store.accountInfo?.idCardNumber, !sid.isEmpty {
                        LabeledContent("学号", value: sid)
                    }
                }

                if let error = store.profileError {
                    Button {
                        Task { await store.loadProfileIfNeeded() }
                    } label: {
                        Text(error).font(.footnote)
                    }
                }

                Button("退出趣智校园", role: .destructive) {
                    if canLogoutQuzhi {
                        showQuzhiLogout = true
                    } else {
                        flow.toast = "设备使用中，无法退出"
                    }
                }
            } else {
                Button {
                    showQuzhiLogin = true
                } label: {
                    Label("登录趣智校园", systemImage: "drop.circle")
                }
            }
        }
    }

    private var ecardAccountSection: some View {
        Section("缴费一卡通账号") {
            Button {
                ecardLoginInitialMode = nil
                showEcardLogin = true
            } label: {
                LabeledContent {
                    HStack(spacing: 4) {
                        Text(ecard.queryMode == .publicQuery ? "免登录" : "登录查询")
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                } label: {
                    Text("查询方式")
                        .foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)

            if ecard.queryMode == .login {
                LabeledContent("学号", value: ecard.isLoggedIn ? ecard.username : "未登录")
            }

            Button {
                roomDraft = ecard.roomNo
                showRoomAlert = true
            } label: {
                LabeledContent {
                    HStack(spacing: 4) {
                        Text(ecard.roomNo.isEmpty ? "未设置" : ecard.roomNo)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                } label: {
                    Text("宿舍号")
                        .foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - 详细设置二级页

private struct DetailedSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appColors) private var colors
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @ObservedObject private var notifications = AppNotifications.shared
    @ObservedObject private var ecard = EcardStore.shared

    @State private var notifyEnabled = Prefs.notifyEnabled
    @State private var trendEnabled = Prefs.trendEnabled
    @State private var balanceSilentEnabled = Prefs.silentRefreshBalance
    @State private var liveActivityEnabled = Prefs.liveActivityEnabled
    @State private var notifyDetailExpanded = false
    @State private var showFirstWeek = false

    private var publicQueryMode: Bool { ecard.queryMode == .publicQuery }

    var body: some View {
        List {
            if model.timetable != nil {
                timetableSettingsSection
            }
            silentRefreshSection
            appearanceSection
            notifySection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("详细设置")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showFirstWeek) {
            if let timetable = model.timetable {
                FirstWeekSheet(
                    firstMonday: timetable.firstMonday,
                    autoFirstMonday: model.autoFirstMonday ?? timetable.firstMonday,
                    isAuto: !model.hasFirstMondayOverride
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .task {
            await notifications.refreshAuthorization()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await notifications.refreshAuthorization() }
            }
        }
    }

    @ViewBuilder
    private var timetableSettingsSection: some View {
        if let timetable = model.timetable {
            Section("课表设置") {
                Button {
                    showFirstWeek = true
                } label: {
                    LabeledContent {
                        HStack(spacing: 6) {
                            Text(model.hasFirstMondayOverride ? "手动" : "自动")
                                .foregroundStyle(Color.secondary)
                            if model.hasFirstMondayOverride {
                                Text(timetable.firstMonday.formatted(.dateTime.year().month().day()))
                                    .foregroundStyle(Color.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "calendar.badge.clock")
                                .foregroundStyle(Color.accentColor)
                            Text("第一周周一")
                                .foregroundStyle(Color.primary)
                        }
                    }
                }
            }
        }
    }

    private var silentRefreshSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { model.silentRefreshEnabled },
                set: { model.update(silentRefreshEnabled: $0) }
            )) {
                Label("教务课程表", systemImage: "calendar")
            }

            Toggle(isOn: $balanceSilentEnabled) {
                Label("趣智校园余额", systemImage: "drop.fill")
            }
            .onChange(of: balanceSilentEnabled) { _, value in
                Prefs.silentRefreshBalance = value
            }

            Toggle(isOn: Binding(
                get: { ecard.silentRefreshEnabled },
                set: { ecard.setSilentRefreshEnabled($0) }
            )) {
                Label("宿舍电费", systemImage: "bolt.fill")
            }
        } header: {
            Text("打开时静默刷新")
        } footer: {
            Text("关闭后只能手动刷新")
        }
    }

    private var appearanceSection: some View {
        Section("外观与个性化") {
            Picker(selection: Binding(
                get: { model.appearance },
                set: { model.update(appearance: $0) }
            )) {
                ForEach(AppAppearance.allCases) { item in
                    Label(item.label, systemImage: item.symbol).tag(item)
                }
            } label: {
                Label("外观主题", systemImage: "circle.lefthalf.filled")
            }

            Toggle("显示洗浴消费趋势", isOn: $trendEnabled)
                .onChange(of: trendEnabled) { _, v in Prefs.trendEnabled = v }

            NavigationLink(value: MineDestination.widgetSettings) {
                Label("小组件", systemImage: "square.grid.2x2")
            }
        }
    }

    private var notifySection: some View {
        Section("通知与实时活动") {
            Toggle("用水状态通知", isOn: $notifyEnabled)
                .onChange(of: notifyEnabled) { _, value in
                    Prefs.notifyEnabled = value
                    if value {
                        Task {
                            _ = await notifications.requestPermission()
                            notifications.settingsChanged()
                        }
                    } else {
                        notifications.settingsChanged()
                    }
                }

            if notifyEnabled {
                if let error = notifications.authorizationError {
                    Text(error).font(.caption).foregroundStyle(colors.danger)
                }
                if notifications.permissionDenied || notifications.authorizationError != nil {
                    Button("前往系统设置开启通知") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }

                DisclosureGroup("详细设置", isExpanded: $notifyDetailExpanded) {
                    Toggle("实时活动（灵动岛）", isOn: $liveActivityEnabled)
                        .onChange(of: liveActivityEnabled) { _, v in
                            Prefs.liveActivityEnabled = v
                            if !v {
                                ShowerActivityManager.shared.endAll()
                            }
                        }
                }
            }
        }
    }

    private var widgetSection: some View {
        Section {
            Picker("课表小组件显示", selection: Binding(
                get: { model.widgetMode },
                set: { model.update(widgetMode: $0) }
            )) {
                ForEach(Array(AppModel.widgetModeLabels.enumerated()), id: \.offset) { index, label in
                    Text(label).tag(index)
                }
            }
        } header: {
            Text("桌面小组件")
        } footer: {
            Text("长按桌面空白处 → 左上角 + → 搜索「上了个学」添加课程表或洗刷刷小组件")
        }
    }
}

// MARK: - 帮助与反馈二级页

private struct HelpFeedbackView: View {
    @EnvironmentObject private var presentation: UserPresentation
    @ObservedObject var flow: ShowerFlow

    var body: some View {
        List {
            Section {
                Button {
                    presentation.page = .log
                } label: {
                    HStack {
                        Label("运行日志", systemImage: "doc.text")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }

                NavigationLink {
                    ContactUsView(flow: flow)
                } label: {
                    Label("联系我们", systemImage: "envelope.open")
                }
            } footer: {
                Text("遇到问题时，可先进入「运行日志」导出脱敏日志文件，再通过「联系我们」发送给开发者排查。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("帮助与反馈")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 联系我们三级页

private struct ContactUsView: View {
    @Environment(\.openURL) private var openURL
    @ObservedObject var flow: ShowerFlow

    private let qrCodeURL = URL(string: "https://ttan-tpo.oss-cn-shenzhen.aliyuncs.com/wechatqrcodeJPG")!
    private let emailAddress = "ttandev@126.com"

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    AsyncImage(url: qrCodeURL) { phase in
                        switch phase {
                        case .empty:
                            ProgressView()
                                .frame(width: 220, height: 220)
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 240, maxHeight: 240)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        case .failure:
                            VStack(spacing: 8) {
                                Image(systemName: "qrcode")
                                    .font(.system(size: 40))
                                    .foregroundStyle(.secondary)
                                Text("二维码加载失败，请检查网络")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 220, height: 220)
                        @unknown default:
                            EmptyView()
                        }
                    }

                    Text("微信扫码添加开发者反馈问题或建议")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } header: {
                Text("微信二维码")
            }

            Section("邮箱联系") {
                Button {
                    openMailComposer()
                } label: {
                    LabeledContent {
                        HStack(spacing: 4) {
                            Text(emailAddress)
                                .foregroundStyle(Color.accentColor)
                            Image(systemName: "arrow.up.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor.opacity(0.7))
                        }
                    } label: {
                        Label("发送邮件", systemImage: "envelope")
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("联系我们")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func openMailComposer() {
        let subject = "上了个学 iOS 反馈".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let url = URL(string: "mailto:\(emailAddress)?subject=\(subject)") else { return }
        openURL(url) { accepted in
            if !accepted {
                UIPasteboard.general.string = emailAddress
                flow.toast = "未检测到邮件客户端，已复制邮箱 \(emailAddress)"
            }
        }
    }
}

// MARK: - 版本二级页（含 GitHub 检测更新）

private struct VersionInfoView: View {
    @Environment(\.openURL) private var openURL
    @ObservedObject private var updateMonitor = AppUpdateMonitor.shared

    @State private var checking = false
    @State private var updateAlertTitle = ""
    @State private var updateAlertMessage = ""
    @State private var releasePageURL: URL?
    @State private var showUpdateAlert = false

    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.6.1"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "13"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image("AppLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Text("上了个学")
                        .font(.title3.weight(.bold))
                    Text("v\(shortVersion) (\(buildNumber))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }

            Section("应用信息") {
                LabeledContent("作者", value: "TTan")
                LabeledContent("当前版本", value: "v\(shortVersion)")
                NavigationLink {
                    PrivacyNoticeView()
                } label: {
                    Text("隐私说明")
                }
            }

            if let latest = updateMonitor.availableVersion {
                Section("最新版本") {
                    LabeledContent("版本", value: "v\(latest)")
                    if let notes = updateMonitor.availableReleaseNotes,
                       !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(notes)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let url = updateMonitor.availableReleaseURL {
                        Button {
                            openURL(url)
                        } label: {
                            Label("前往 GitHub 查看下载", systemImage: "arrow.up.right")
                        }
                    }
                }
            }

            Section {
                Button {
                    Task { await checkForUpdates() }
                } label: {
                    HStack {
                        Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if checking {
                            ProgressView()
                        }
                    }
                }
                .disabled(checking)
            } footer: {
                Text("通过 GitHub Releases 检测新版本，仅提示更新，不自动下载安装包。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("关于上了个学")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // 每次进入版本页都强制静默刷新一次，保证版本号、更新日志和下载链接是最新的
            await updateMonitor.refreshForVersionPage()
        }
        .alert(updateAlertTitle, isPresented: $showUpdateAlert) {
            if let url = releasePageURL {
                Button("前往 GitHub 查看") { openURL(url) }
                Button("稍后", role: .cancel) {}
            } else {
                Button("好", role: .cancel) {}
            }
        } message: {
            Text(updateAlertMessage)
        }
    }

    private func checkForUpdates() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }

        do {
            let result = try await AppUpdateMonitor.shared.checkManually()
            if result.isNewer {
                updateAlertTitle = "发现新版本 v\(result.latest)"
                updateAlertMessage = "当前版本为 v\(shortVersion)，GitHub 已有更新版本可前往查看。"
                releasePageURL = result.htmlURL
            } else {
                updateAlertTitle = "已是最新版本"
                updateAlertMessage = "当前版本 v\(shortVersion) 已是最新版本。"
                releasePageURL = nil
            }
            showUpdateAlert = true
        } catch {
            updateAlertTitle = "检查更新失败"
            updateAlertMessage = "暂时无法连接 GitHub，请稍后重试。"
            releasePageURL = nil
            showUpdateAlert = true
        }
    }
}

// MARK: - 刷新对比结果

struct RefreshDiffSheet: View {
    let diff: TimetableDiff
    let onClose: () -> Void

    private var removedCount: Int { diff.changes.filter { $0.kind == .removed }.count }
    private var addedCount: Int { diff.changes.filter { $0.kind == .added }.count }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(diff.changes) { change in
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(change.name)
                                    .font(.subheadline.weight(.medium))
                                Text(change.detail)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: change.kind == .added
                                  ? "plus.circle.fill" : "minus.circle.fill")
                                .foregroundStyle(change.kind == .added
                                                 ? Color.green : Color.orange)
                        }
                    }
                } header: {
                    Text(summaryLine)
                } footer: {
                    Text("只对比节次与周次，不判断是调课还是停课——"
                         + "同一门课在教务系统中可能被拆成多条记录，无法可靠配对")
                }
            }
            .navigationTitle("课表有更新")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("好", action: onClose)
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var summaryLine: String {
        var parts: [String] = []
        if removedCount > 0 { parts.append("减少 \(removedCount) 处") }
        if addedCount > 0 { parts.append("新增 \(addedCount) 处") }
        return "与上次相比：" + parts.joined(separator: "，")
    }
}

// MARK: - 学期第一周校准

struct FirstWeekSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private let autoFirstMonday: Date

    @State private var selection: Date
    @State private var useAuto: Bool

    init(firstMonday: Date, autoFirstMonday: Date, isAuto: Bool) {
        self.autoFirstMonday = autoFirstMonday
        _selection = State(initialValue: firstMonday)
        _useAuto = State(initialValue: isAuto)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                autoButton
                Divider()
                DatePicker("第一周周一", selection: Binding(
                    get: { selection },
                    set: {
                        selection = mondayOfWeek(containing: $0)
                        useAuto = false
                    }
                ), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(.horizontal, 6)
                .padding(.top, 2)

                footer
                Spacer(minLength: 0)
            }
            .navigationTitle("学期第一周")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { apply() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var autoButton: some View {
        Button {
            useAuto = true
            selection = autoFirstMonday
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 26)

                VStack(alignment: .leading, spacing: 1) {
                    Text("自动识别")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("按学年学期推算：\(dateText(autoFirstMonday))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Image(systemName: useAuto ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(useAuto ? Color.accentColor : Color.secondary.opacity(0.5))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("「第一周周一」决定第几周的计算起点，改错会让所有周次整体偏移。")
            Text(useAuto
                 ? "当前使用自动识别。在日历上选一天会切换为手动校准，点「完成」后生效。"
                 : "手动校准已选中：选任意一天都会对齐到所在周的周一，点「完成」后生效。")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }

    private func apply() {
        if useAuto {
            model.resetFirstMonday()
        } else {
            model.update(firstMonday: selection)
        }
        dismiss()
    }

    private func dateText(_ date: Date) -> String {
        date.formatted(.dateTime.year().month().day())
    }
}

// MARK: - 隐私说明

private struct PrivacyNoticeView: View {
    var body: some View {
        List {
            Section("账号与凭证存储") {
                Text("教务系统、趣智校园与缴费一卡通的账号密码及登录凭证仅加密保存在本机钥匙串中，用于课表、成绩、考试、校园用水与宿舍电费查询，不会上传至任何第三方服务器。退出登录或关闭「记住密码」时将立即清除对应凭证。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            }
            Section("数据直连与免登录查询") {
                Text("教务数据、趣智校园及登录模式下的宿舍电费均由本机直连对应服务；选择「宿舍电费 · 免登录」时，仅向同学维护的公开查询接口提交你填写的宿舍号以获取剩余电量，不包含个人学号或身份信息。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            }
            Section("设备权限与本地日志") {
                Text("蓝牙与相机权限仅用于搜索、扫码绑定与控制校园热水器；应用运行日志仅保存在本机，仅在你主动点击导出时由你自行分享。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            }
            Section("桌面小组件与版本检查") {
                Text("桌面小组件仅读取本机同步的课表、电量与设备状态快照，不保存任何账号密码；检查更新仅请求公开的 GitHub Releases 信息。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("隐私说明")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 小组件引导状态管理

enum WidgetGuideStore {
    private static let keySeen = "wts_widget_guide_seen_v1"
    private static let keyEligibleSession = "wts_widget_guide_eligible_session_v1"
    private static let keyLastDismissedAt = "wts_widget_guide_last_dismissed_v1"
    /// 关闭弹窗（非「不再提示」）后的冷却时长：7 天（168 小时）
    static let snoozeInterval: TimeInterval = 7 * 24 * 60 * 60

    static var isSeen: Bool {
        UserDefaults.standard.bool(forKey: keySeen)
    }

    /// 永久标记已读（点击「不再提示」或检测到桌面已添加任意小组件）；覆盖安装不丢失
    static func markSeen() {
        UserDefaults.standard.set(true, forKey: keySeen)
    }

    /// 暂时关闭弹窗：记录关闭时间，一周（168 小时）后再提示
    static func markSnoozed(now: Date = Date()) {
        guard !isSeen else { return }
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: keyLastDismissedAt)
    }

    /// 首次满足四项条件之一时记录当前会话 ID，留到下次打开 App 再检查是否弹窗
    static func markEligibleIfNeeded(sessionToken: String) {
        guard !isSeen else { return }
        if UserDefaults.standard.string(forKey: keyEligibleSession) == nil {
            UserDefaults.standard.set(sessionToken, forKey: keyEligibleSession)
        }
    }

    /// 是否已满足下次打开且超过冷却期的检查条件
    static func shouldCheckOnSession(_ sessionToken: String, now: Date = Date()) -> Bool {
        guard !isSeen,
              let eligibleSession = UserDefaults.standard.string(forKey: keyEligibleSession),
              !eligibleSession.isEmpty,
              eligibleSession != sessionToken else {
            return false
        }
        let lastDismissed = UserDefaults.standard.double(forKey: keyLastDismissedAt)
        if lastDismissed > 0, now.timeIntervalSince1970 - lastDismissed < snoozeInterval {
            return false
        }
        return true
    }

    static func fetchAddedWidgetKinds() async -> Set<String> {
        await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                switch result {
                case .success(let infos):
                    let valid = Set(WtsWidgetKind.allCases.map(\.rawValue))
                    let added = Set(infos.map(\.kind).filter { valid.contains($0) })
                    continuation.resume(returning: added)
                case .failure:
                    continuation.resume(returning: [])
                }
            }
        }
    }
}

// MARK: - 小组件管理页（我的 → 详细设置 → 外观与个性化 → 小组件）

struct WidgetSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var addedKinds: Set<String> = []
    @State private var loadingStatus = true
    @State private var styleRevision = UUID()
    @State private var editingKind: WtsWidgetKind?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    guideStep(index: "1", text: "在桌面空白处长按，直到图标开始抖动")
                    guideStep(index: "2", text: "点左上角「+」（iOS 18 点「编辑 → 添加小组件」）")
                    guideStep(index: "3", text: "搜索「上了个学」，选好对应尺寸拖到桌面即可")
                }
                .padding(.vertical, 4)
            } header: {
                Text("如何添加到桌面")
            }

            Section {
                ForEach(WtsWidgetKind.allCases) { kind in
                    let isAdded = addedKinds.contains(kind.rawValue)
                    let style = WidgetStyleStore.style(for: kind)
                    Button {
                        editingKind = kind
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.12))
                                    .frame(width: 38, height: 38)
                                Image(systemName: kind.symbol)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(kind.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(kind.sizeLabel)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.secondary.opacity(0.14), in: Capsule())
                                }
                                Text(style.isCustomized ? "已自定义样式 · \(kind.subtitle)" : kind.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if !loadingStatus {
                                Text(isAdded ? "已添加" : "未添加")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(isAdded ? Color.green : Color.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        (isAdded ? Color.green : Color.secondary).opacity(0.12),
                                        in: Capsule()
                                    )
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(loadingStatus ? "桌面小组件" : "桌面小组件（已添加 \(addedKinds.count)/\(WtsWidgetKind.allCases.count)）")
            } footer: {
                Text("点击任意小组件可更换自定义背景图或调整文字颜色。")
            }
            .id(styleRevision)

            Section("课表小组件显示") {
                Picker("小号课表显示模式", selection: Binding(
                    get: { model.widgetMode },
                    set: { model.update(widgetMode: $0) }
                )) {
                    ForEach(Array(AppModel.widgetModeLabels.enumerated()), id: \.offset) { index, label in
                        Text(label).tag(index)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("小组件")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await refreshStatus()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refreshStatus() }
            }
        }
        .sheet(item: $editingKind) { kind in
            WidgetStyleEditorView(kind: kind) {
                styleRevision = UUID()
            }
        }
    }

    private func refreshStatus() async {
        let kinds = await WidgetGuideStore.fetchAddedWidgetKinds()
        addedKinds = kinds
        loadingStatus = false
        if !kinds.isEmpty {
            WidgetGuideStore.markSeen()
        }
    }

    private func guideStep(index: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(index)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Color.accentColor, in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
    }
}

// MARK: - 单个小组件半屏编辑抽屉（选图后丝滑展开为全屏裁切，裁切完缩回半屏）

private struct WidgetStyleEditorView: View {
    let kind: WtsWidgetKind
    let onChanged: () -> Void

    private static let compactDetent: PresentationDetent = .fraction(0.68)

    @State private var style: WidgetCustomStyle
    @State private var previewImage: UIImage?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var pendingCropImage: UIImage?
    @State private var customColor: Color
    @State private var savingPhoto = false
    @State private var sheetDetent: PresentationDetent = Self.compactDetent

    private struct ColorPreset: Identifiable {
        let id: String
        let name: String
        let hex: String?
        let swatch: Color
    }

    private let presets: [ColorPreset] = [
        .init(id: "default", name: "默认", hex: nil, swatch: .clear),
        .init(id: "white", name: "纯白", hex: "#FFFFFF", swatch: .white),
        .init(id: "black", name: "纯黑", hex: "#111827", swatch: Color(red: 17/255, green: 24/255, blue: 39/255)),
        .init(id: "light_gray", name: "浅灰", hex: "#E5E7EB", swatch: Color(red: 229/255, green: 231/255, blue: 235/255)),
        .init(id: "dark_gray", name: "深灰", hex: "#374151", swatch: Color(red: 55/255, green: 65/255, blue: 81/255)),
        .init(id: "warm_yellow", name: "暖黄", hex: "#FEF08A", swatch: Color(red: 254/255, green: 240/255, blue: 138/255)),
        .init(id: "campus_blue", name: "校园蓝", hex: "#2563EB", swatch: Color(red: 37/255, green: 99/255, blue: 235/255))
    ]

    init(kind: WtsWidgetKind, onChanged: @escaping () -> Void) {
        self.kind = kind
        self.onChanged = onChanged
        let current = WidgetStyleStore.style(for: kind)
        _style = State(initialValue: current)
        _previewImage = State(initialValue: WidgetStyleStore.backgroundImage(for: kind))
        _customColor = State(initialValue: WidgetStyleStore.color(fromHex: current.textColorHex) ?? .white)
    }

    private var isWide: Bool {
        kind == .kcbMedium || kind == .showerMulti
    }

    private var isCropping: Bool {
        pendingCropImage != nil
    }

    var body: some View {
        ZStack {
            if let source = pendingCropImage {
                WidgetImageCropperView(
                    image: source,
                    aspectRatio: isWide ? 2.12 : 1.0,
                    outputSize: isWide ? CGSize(width: 720, height: 340) : CGSize(width: 540, height: 540),
                    title: "裁切背景（\(kind.sizeLabel)）",
                    onCancel: {
                        exitCropMode()
                    },
                    onConfirm: { cropped in
                        if WidgetStyleStore.saveBackgroundUIImage(cropped, for: kind) {
                            reloadState()
                            AppToastCenter.shared.show("背景已更新，桌面小组件将自动刷新")
                        } else {
                            AppToastCenter.shared.show("保存背景失败，请重试")
                        }
                        exitCropMode()
                    }
                )
                .transition(.opacity)
            } else {
                editorSheetContent
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.88), value: isCropping)
        .presentationDetents([Self.compactDetent, .large], selection: $sheetDetent)
        .presentationDragIndicator(isCropping ? .hidden : .visible)
        .interactiveDismissDisabled(isCropping)
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            savingPhoto = true
            Task {
                defer {
                    savingPhoto = false
                    selectedPhoto = nil
                }
                if let data = try? await item.loadTransferable(type: Data.self),
                   let raw = UIImage(data: data) {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                        sheetDetent = .large
                        pendingCropImage = raw
                    }
                } else {
                    AppToastCenter.shared.show("图片读取失败，请重试")
                }
            }
        }
    }

    private func exitCropMode() {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
            pendingCropImage = nil
            sheetDetent = Self.compactDetent
        }
    }

    private var editorSheetContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 标题
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.displayName)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.primary)
                    Text("\(kind.sizeLabel) · \(kind.subtitle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 18)

                // 预览卡片
                HStack {
                    Spacer()
                    previewCard
                        .frame(width: isWide ? 284 : 148, height: 148)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                    Spacer()
                }
                .padding(.vertical, 2)

                // 背景图片操作行
                HStack(spacing: 10) {
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        HStack(spacing: 6) {
                            if savingPhoto {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(0.85)
                            } else {
                                Image(systemName: "photo.on.rectangle")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            Text("更换自定义背景")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(savingPhoto)

                    if style.hasCustomBackground {
                        Button {
                            WidgetStyleStore.clearBackground(for: kind)
                            reloadState()
                            AppToastCenter.shared.show("已恢复默认背景")
                        } label: {
                            Text("重置背景")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 14)
                                .frame(height: 44)
                                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                // 文字颜色选择
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("文字颜色")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        ColorPicker("", selection: $customColor, supportsOpacity: false)
                            .labelsHidden()
                            .onChange(of: customColor) { _, newColor in
                                if let hex = WidgetStyleStore.hex(from: newColor) {
                                    WidgetStyleStore.setTextColorHex(hex, for: kind)
                                    reloadState()
                                }
                            }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(presets) { preset in
                                let selected = (style.textColorHex == preset.hex)
                                Button {
                                    WidgetStyleStore.setTextColorHex(preset.hex, for: kind)
                                    reloadState()
                                } label: {
                                    VStack(spacing: 5) {
                                        ZStack {
                                            if preset.hex == nil {
                                                Circle()
                                                    .fill(
                                                        AngularGradient(
                                                            colors: [.white, .gray, .black, .white],
                                                            center: .center
                                                        )
                                                    )
                                                    .frame(width: 28, height: 28)
                                            } else {
                                                Circle()
                                                    .fill(preset.swatch)
                                                    .frame(width: 28, height: 28)
                                            }
                                            Circle()
                                                .strokeBorder(
                                                    selected ? Color.accentColor : Color.secondary.opacity(0.3),
                                                    lineWidth: selected ? 2.5 : 1
                                                )
                                                .frame(width: 34, height: 34)
                                        }
                                        Text(preset.name)
                                            .font(.caption2)
                                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    Text("更换自定义背景后，如果文字看不清，可在此调整文字颜色。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if style.isCustomized {
                    Divider()
                    Button(role: .destructive) {
                        WidgetStyleStore.reset(for: kind)
                        reloadState()
                        AppToastCenter.shared.show("已恢复默认样式")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 13, weight: .semibold))
                            Text("恢复默认样式")
                                .font(.system(size: 14, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 22)
        }
    }

    private func reloadState() {
        style = WidgetStyleStore.style(for: kind)
        previewImage = WidgetStyleStore.backgroundImage(for: kind)
        if let c = WidgetStyleStore.color(fromHex: style.textColorHex) {
            customColor = c
        }
        onChanged()
    }

    @ViewBuilder
    private var previewCard: some View {
        let textOverride = WidgetStyleStore.color(fromHex: style.textColorHex)
        ZStack {
            if let img = previewImage {
                GeometryReader { geo in
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            } else {
                defaultBackground
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: kind.symbol)
                        .font(.system(size: 12, weight: .bold))
                    Text(kind.displayName)
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                Text(sampleHeadline)
                    .font(.system(size: isWide ? 20 : 22, weight: .bold, design: .rounded))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Text(sampleSubtitle)
                    .font(.system(size: 11, weight: .medium))
                    .opacity(0.78)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(textOverride ?? defaultTextColor)
            .padding(14)
        }
    }

    private var defaultTextColor: Color {
        switch kind {
        case .kcbSmall, .kcbMedium: return .white
        default: return .primary
        }
    }

    @ViewBuilder
    private var defaultBackground: some View {
        switch kind {
        case .kcbSmall, .kcbMedium:
            LinearGradient(
                colors: [
                    Color(red: 0.62, green: 0.78, blue: 0.92),
                    Color(red: 0.24, green: 0.42, blue: 0.65)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .electricity:
            LinearGradient(
                colors: [Color(red: 1.0, green: 0.97, blue: 0.94), Color(red: 1.0, green: 0.94, blue: 0.88)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .showerCompact, .showerMulti:
            LinearGradient(
                colors: [Color(red: 0.95, green: 0.97, blue: 1.0), Color(red: 0.92, green: 0.95, blue: 0.99)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .pddParcel:
            LinearGradient(
                colors: [Color(red: 1.0, green: 0.97, blue: 0.96), Color.white],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var sampleHeadline: String {
        switch kind {
        case .kcbSmall, .kcbMedium: return "计算机科学"
        case .electricity: return "56.44 度"
        case .showerCompact, .showerMulti: return "¥ 1.80"
        case .pddParcel: return "身份码 · 快递"
        }
    }

    private var sampleSubtitle: String {
        switch kind {
        case .kcbSmall: return "1-2 节 · 东 101"
        case .kcbMedium: return "第 1/20 周"
        case .electricity: return "宿舍 1-101"
        case .showerCompact, .showerMulti: return "101 房 · 空闲"
        case .pddParcel: return "一键跳转拼多多取件"
        }
    }
}

// MARK: - 小组件背景原生 UIScrollView 交互裁切页（支持双指中心缩放与惯性拖动）

private final class WidgetCropperController {
    var captureAction: (() -> UIImage?)?
}

private struct WidgetScrollCropCanvas: UIViewRepresentable {
    let image: UIImage
    let cropSize: CGSize
    let outputSize: CGSize
    let controller: WidgetCropperController

    func makeCoordinator() -> Coordinator {
        Coordinator(image: image, outputSize: outputSize)
    }

    func makeUIView(context: Context) -> UIView {
        let container = PassThroughCropContainer()
        container.backgroundColor = .clear
        container.clipsToBounds = true

        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.bounces = true
        scrollView.decelerationRate = .fast
        scrollView.clipsToBounds = false
        scrollView.contentInsetAdjustmentBehavior = .never

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleToFill
        imageView.frame = CGRect(origin: .zero, size: image.size)
        scrollView.addSubview(imageView)

        container.scrollView = scrollView
        container.cropSize = cropSize
        container.onLayoutCropSize = { [weak coordinator = context.coordinator] size in
            coordinator?.configureInitialZoom(for: size)
        }
        container.addSubview(scrollView)

        context.coordinator.scrollView = scrollView
        context.coordinator.imageView = imageView

        controller.captureAction = { [weak coordinator = context.coordinator] in
            coordinator?.renderCroppedImage()
        }

        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard let container = uiView as? PassThroughCropContainer else { return }
        container.cropSize = cropSize
        container.setNeedsLayout()
        container.layoutIfNeeded()
    }

    /// 把整个裁切页空白区域的双指缩放与拖动都转发给居中的 UIScrollView，体验和系统相册一致
    final class PassThroughCropContainer: UIView {
        weak var scrollView: UIScrollView?
        var cropSize: CGSize = .zero
        var onLayoutCropSize: ((CGSize) -> Void)?

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            scrollView ?? super.hitTest(point, with: event)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let sv = scrollView,
                  bounds.width > 0, bounds.height > 0,
                  cropSize.width > 0, cropSize.height > 0 else { return }
            let targetFrame = CGRect(
                x: (bounds.width - cropSize.width) / 2,
                y: (bounds.height - cropSize.height) / 2,
                width: cropSize.width,
                height: cropSize.height
            )
            if sv.frame != targetFrame {
                sv.frame = targetFrame
                onLayoutCropSize?(cropSize)
            }
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let image: UIImage
        let outputSize: CGSize
        weak var scrollView: UIScrollView?
        weak var imageView: UIImageView?
        private var configuredForSize: CGSize = .zero

        init(image: UIImage, outputSize: CGSize) {
            self.image = image
            self.outputSize = outputSize
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func configureInitialZoom(for cropSize: CGSize) {
            guard let scrollView, let imageView else { return }
            guard cropSize.width > 10, cropSize.height > 10 else { return }
            if abs(configuredForSize.width - cropSize.width) < 1,
               abs(configuredForSize.height - cropSize.height) < 1 {
                return
            }
            configuredForSize = cropSize

            let imgW = max(image.size.width, 1)
            let imgH = max(image.size.height, 1)
            let minScale = max(cropSize.width / imgW, cropSize.height / imgH)

            // 重置 transform 与缩放状态后再设 bounds/center，避免 UIKit 在非单位矩阵下修改 frame 导致视图不可见
            scrollView.minimumZoomScale = 1.0
            scrollView.maximumZoomScale = 1.0
            scrollView.zoomScale = 1.0
            imageView.transform = .identity
            imageView.bounds = CGRect(x: 0, y: 0, width: imgW, height: imgH)
            imageView.center = CGPoint(x: imgW / 2, y: imgH / 2)
            scrollView.contentSize = CGSize(width: imgW, height: imgH)

            scrollView.minimumZoomScale = minScale
            scrollView.maximumZoomScale = minScale * 5.0
            scrollView.zoomScale = minScale

            let contentW = imgW * minScale
            let contentH = imgH * minScale
            let offsetX = max(0, (contentW - cropSize.width) / 2)
            let offsetY = max(0, (contentH - cropSize.height) / 2)
            scrollView.contentOffset = CGPoint(x: offsetX, y: offsetY)
        }

        func renderCroppedImage() -> UIImage? {
            guard let scrollView else { return nil }
            let zoom = max(scrollView.zoomScale, 0.0001)
            let visibleX = scrollView.contentOffset.x / zoom
            let visibleY = scrollView.contentOffset.y / zoom
            let visibleW = scrollView.bounds.width / zoom
            let visibleH = scrollView.bounds.height / zoom

            let scaleX = outputSize.width / max(visibleW, 1)
            let scaleY = outputSize.height / max(visibleH, 1)
            let drawRect = CGRect(
                x: -visibleX * scaleX,
                y: -visibleY * scaleY,
                width: image.size.width * scaleX,
                height: image.size.height * scaleY
            )
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: outputSize, format: format).image { _ in
                image.draw(in: drawRect)
            }
        }
    }
}

private struct WidgetImageCropperView: View {
    let image: UIImage
    let aspectRatio: CGFloat
    let outputSize: CGSize
    let title: String
    let onCancel: () -> Void
    let onConfirm: (UIImage) -> Void

    @State private var controller = WidgetCropperController()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geo in
                let maxW = max(160, geo.size.width - 44)
                let maxH = max(160, geo.size.height - 220)
                let cropW = min(maxW, maxH * aspectRatio)
                let cropH = cropW / aspectRatio
                let cropSize = CGSize(width: cropW, height: cropH)

                ZStack {
                    WidgetScrollCropCanvas(
                        image: image,
                        cropSize: cropSize,
                        outputSize: outputSize,
                        controller: controller
                    )
                    .frame(width: geo.size.width, height: geo.size.height)

                    // 裁切框外部暗遮罩（严格居中于屏幕）
                    Rectangle()
                        .fill(Color.black.opacity(0.62))
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .frame(width: cropW, height: cropH)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .allowsHitTesting(false)

                    // 裁切框描边
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.92), lineWidth: 1.5)
                        .frame(width: cropW, height: cropH)
                        .allowsHitTesting(false)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }

            VStack {
                HStack {
                    Button("取消") { onCancel() }
                        .foregroundStyle(.white)
                    Spacer()
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Spacer()
                    Button("使用") {
                        if let cropped = controller.captureAction?() {
                            onConfirm(cropped)
                        }
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                Spacer()

                Text("双指缩放并拖动图片，调整小组件显示区域")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.bottom, 28)
            }
        }
    }
}

// MARK: - 首次小组件引导半屏抽屉

struct WidgetGuideSheet: View {
    let onGoAdd: () -> Void
    let onNeverRemind: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Text("小组件或许能让你的生活更方便！")
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .padding(.top, 22)
                .padding(.horizontal, 20)

            // 三个脱敏占位小组件预览：宿舍电费 / 今日课表(小) / 洗刷刷(小)
            HStack(spacing: 10) {
                electricityPreview
                    .rotationEffect(.degrees(-4))
                    .offset(y: 6)
                coursePreview
                    .scaleEffect(1.06)
                    .zIndex(1)
                showerPreview
                    .rotationEffect(.degrees(4))
                    .offset(y: 6)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)

            Spacer(minLength: 4)

            VStack(spacing: 10) {
                Button(action: onGoAdd) {
                    Text("去添加")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                Button(action: onNeverRemind) {
                    Text("不再提示")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var electricityPreview: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.orange.opacity(0.18))
                        .frame(width: 16, height: 16)
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.orange)
                }
                Text("宿舍电费")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.black)
                Spacer(minLength: 0)
            }
            Text("宿舍 1-101")
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(.gray)
            Spacer(minLength: 0)
            Text("56.44 度")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.black)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .center)
            Spacer(minLength: 0)
            HStack {
                Text("-0.82度")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(.orange)
                Spacer()
                Text("12/15")
                    .font(.system(size: 7.5))
                    .foregroundStyle(.gray)
            }
        }
        .padding(9)
        .frame(width: 104, height: 104)
        .background(
            LinearGradient(
                colors: [Color(red: 1.0, green: 0.98, blue: 0.94), Color(red: 1.0, green: 0.94, blue: 0.88)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .shadow(color: .black.opacity(0.10), radius: 8, y: 4)
    }

    private var coursePreview: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                Text("12月15日")
                    .font(.system(size: 8.5, weight: .semibold))
                Text("周二")
                    .font(.system(size: 8.5))
                    .opacity(0.75)
                Spacer(minLength: 0)
                Text("明天")
                    .font(.system(size: 7, weight: .semibold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.white.opacity(0.28)))
            }
            Spacer(minLength: 2)
            Text("1-2 节")
                .font(.system(size: 9, weight: .semibold))
                .opacity(0.78)
            Text("计算机科学")
                .font(.system(size: 12, weight: .bold))
                .lineLimit(2)
            Text("东 101")
                .font(.system(size: 8))
                .opacity(0.78)
            Spacer(minLength: 2)
            Text("还有 2 堂课")
                .font(.system(size: 7.5))
                .opacity(0.65)
        }
        .foregroundStyle(.white)
        .padding(10)
        .frame(width: 112, height: 112)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.62, green: 0.78, blue: 0.92),
                    Color(red: 0.44, green: 0.62, blue: 0.84),
                    Color(red: 0.16, green: 0.32, blue: 0.52)
                ],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
    }

    private var showerPreview: some View {
        let blue = Color(red: 31/255, green: 106/255, blue: 242/255)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color(red: 34/255, green: 197/255, blue: 94/255))
                    .frame(width: 5, height: 5)
                Text("101 房")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.black)
                Spacer(minLength: 0)
                Text("空闲")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(Color(red: 34/255, green: 197/255, blue: 94/255))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.green.opacity(0.14), in: Capsule())
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("上次消费")
                    .font(.system(size: 7))
                    .foregroundStyle(.gray)
                Text("¥ 1.80")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 3) {
                Image(systemName: "power")
                    .font(.system(size: 8.5, weight: .bold))
                Text("开阀")
                    .font(.system(size: 8.5, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 22)
            .background(blue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(9)
        .frame(width: 104, height: 104)
        .background(
            LinearGradient(
                colors: [Color(red: 0.96, green: 0.98, blue: 1.0), Color(red: 0.92, green: 0.95, blue: 0.99)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .shadow(color: .black.opacity(0.10), radius: 8, y: 4)
    }
}
