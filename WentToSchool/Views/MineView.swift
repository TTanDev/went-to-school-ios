import SwiftUI
import UIKit

/// 统一的「我的」页：
/// - 置顶「账号管理」二级页（教务系统账号与趣智校园账号）
/// - 课表与教务（刷新教务数据、本学期、上次更新）
/// - 更多（详细设置二级页、帮助与反馈二级页、版本二级页）
struct MineView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var presentation: UserPresentation
    @EnvironmentObject private var store: AppDataStore

    @ObservedObject var flow: ShowerFlow

    @State private var showJwxtLogin = false
    @State private var showResult = false
    @State private var resultMessage = ""
    @State private var refreshingAllAcademic = false
    @State private var showDiff = false
    @State private var pendingDiff: TimetableDiff?
    @State private var diffForSheet: TimetableDiff?

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.3"
    }

    private var accountSummaryText: String {
        let jwxt = model.hasCredential
            ? (model.timetable?.studentName.isEmpty == false ? model.timetable!.studentName : "已登录")
            : "未登录"
        let quzhi = session.isLoggedIn ? "已登录" : "未登录"
        return "教务：\(jwxt) · 趣智校园：\(quzhi)"
    }

    var body: some View {
        NavigationStack {
            List {
                accountEntrySection
                if model.hasCredential || model.timetable != nil {
                    academicSection
                }
                moreSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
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
            NavigationLink {
                DetailedSettingsView()
            } label: {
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
                    Text("v\(appVersion)")
                        .foregroundStyle(.secondary)
                } label: {
                    Label("版本", systemImage: "info.circle")
                }
            }
        }
    }
}

// MARK: - 账号管理二级页

private struct AccountManagementView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var presentation: UserPresentation
    @EnvironmentObject private var store: AppDataStore

    @ObservedObject var flow: ShowerFlow

    @State private var showJwxtLogin = false
    @State private var showJwxtLogout = false
    @State private var showQuzhiLogin = false
    @State private var showQuzhiLogout = false
    @State private var manageExpanded = false

    private var canLogoutQuzhi: Bool {
        flow.activeOrder == nil && flow.restoredOrders.isEmpty && !flow.controlBusy
    }

    var body: some View {
        List {
            jwxtAccountSection
            quzhiAccountSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("账号管理")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showJwxtLogin) { JwxtLoginView() }
        .sheet(isPresented: $showQuzhiLogin) { QuzhiLoginView() }
        .sheet(item: $presentation.dialog) { dialog in
            switch dialog {
            case .phone:
                ChangePhoneDialog(
                    currentPhone: Session.shared.telephone,
                    onDismiss: { presentation.dialog = nil },
                    onSuccess: { flow.toast = "手机号已更换" }
                )
            case .password:
                ChangePasswordDialog(
                    currentPhone: Session.shared.telephone,
                    onSuccess: { flow.toast = "密码已修改" }
                ) { presentation.dialog = nil }
            }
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

                DisclosureGroup("安全设置", isExpanded: $manageExpanded) {
                    Button {
                        presentation.dialog = .phone
                    } label: {
                        HStack {
                            Text("更换手机号")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Button {
                        presentation.dialog = .password
                    } label: {
                        HStack {
                            Text("修改密码")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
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
}

// MARK: - 详细设置二级页

private struct DetailedSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appColors) private var colors
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @ObservedObject private var notifications = AppNotifications.shared

    @State private var notifyEnabled = Prefs.notifyEnabled
    @State private var trendEnabled = Prefs.trendEnabled
    @State private var liveActivityEnabled = Prefs.liveActivityEnabled
    @State private var notifyDetailExpanded = false
    @State private var showFirstWeek = false

    var body: some View {
        List {
            if model.timetable != nil {
                timetableSettingsSection
            }
            appearanceSection
            notifySection
            widgetSection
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

                Toggle(isOn: Binding(
                    get: { model.silentRefreshEnabled },
                    set: { model.update(silentRefreshEnabled: $0) }
                )) {
                    Label("打开时静默刷新课表", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                }
            }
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

    @State private var checking = false
    @State private var updateAlertTitle = ""
    @State private var updateAlertMessage = ""
    @State private var releasePageURL: URL?
    @State private var showUpdateAlert = false

    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.3"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "4"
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
        .navigationTitle("版本")
        .navigationBarTitleDisplayMode(.inline)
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

    private struct GitHubRelease: Decodable {
        let tag_name: String
        let name: String?
        let html_url: String
    }

    private func checkForUpdates() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }

        guard let url = URL(string: "https://api.github.com/repos/TTanDev/went-to-school-ios/releases/latest") else {
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw URLError(.badServerResponse)
            }
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            if isVersion(latest, newerThan: shortVersion) {
                updateAlertTitle = "发现新版本 v\(latest)"
                updateAlertMessage = "当前版本为 v\(shortVersion)，GitHub 已有更新版本可前往查看。"
                releasePageURL = URL(string: release.html_url)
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

    /// 语义化版本比较：例如 1.2.0 > 1.1.2
    private func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
        let a = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va != vb { return va > vb }
        }
        return false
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
