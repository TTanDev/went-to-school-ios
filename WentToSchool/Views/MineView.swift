import SwiftUI
import UIKit
import Combine
import PhotosUI
import WidgetKit
import CoreMotion
import ImageIO

/// 「我的」Tab 内可由外部或搜索直达的各级路由
enum MineDestination: Hashable {
    case accountManagement
    case ecardQueryMode
    case detailedSettings
    case courseAppearance
    case studentLevelCardSettings
    case widgetSettings
    case helpFeedback
    case contactUs
    case versionInfo
    case featureIntro
    case privacyNotice
}

/// 搜索跳转后的跨页聚焦与 1.5s 高亮协调器
@MainActor
final class MineSearchNavigator: ObservableObject {
    @Published var targetAnchor: String?
    @Published var highlightAnchor: String?
    @Published var revision = UUID()
    @Published var expandNotifyDetail = false

    private var clearTask: Task<Void, Never>?

    func focus(anchor: String?, expandNotifyDetail: Bool = false) {
        self.targetAnchor = anchor
        self.expandNotifyDetail = expandNotifyDetail
        self.revision = UUID()
    }

    func triggerHighlight(for anchor: String) {
        clearTask?.cancel()
        withAnimation(.easeIn(duration: 0.18)) {
            highlightAnchor = anchor
        }
        clearTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) {
                if highlightAnchor == anchor {
                    highlightAnchor = nil
                }
            }
            if targetAnchor == anchor {
                targetAnchor = nil
            }
        }
    }
}

private struct MineSearchHighlightModifier: ViewModifier {
    let anchor: String
    @ObservedObject var nav: MineSearchNavigator

    func body(content: Content) -> some View {
        content
            .id(anchor)
            .listRowBackground(
                nav.highlightAnchor == anchor
                    ? Color.accentColor.opacity(0.18)
                    : nil
            )
    }
}

private extension View {
    func mineSearchAnchor(_ anchor: String, nav: MineSearchNavigator) -> some View {
        modifier(MineSearchHighlightModifier(anchor: anchor, nav: nav))
    }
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
    @State private var diffDetent: PresentationDetent = .medium
    @State private var pendingDiff: TimetableDiff?
    @State private var diffForSheet: TimetableDiff?
    @StateObject private var searchNav = MineSearchNavigator()
    @AppStorage("showStudentLevelCard") private var showLevelCard = true
    @State private var isSearching = false
    @State private var searchQuery = ""
    @State private var searchHistory: [String] = MineSearchHistory.load()
    @FocusState private var searchFieldFocused: Bool

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.7.1"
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
            List {
                if showLevelCard, let tt = model.timetable {
                    Section {
                        EmptyView()
                    } header: {
                        StudentLevelCardView(info: StudentLevelInfo.make(from: tt))
                            .textCase(nil)
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 4, trailing: 16))
                    }
                }
                accountEntrySection
                academicSection
                moreSection
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
            .listSectionSpacing(14)
            .overlay {
                ZStack {
                    Color(.systemBackground)
                        .ignoresSafeArea(.all)
                    mineSearchPanel
                }
                .ignoresSafeArea(.keyboard)
                .opacity(isSearching ? 1 : 0)
                .allowsHitTesting(isSearching)
                .transaction { $0.animation = nil }
            }
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .principal) {
                        mineHeaderBar
                    }
                    .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .principal) {
                        mineHeaderBar
                    }
                }
            }
            .sheet(isPresented: $showJwxtLogin) { JwxtLoginView() }
            .alert("教务数据刷新结果", isPresented: $showResult) {
                Button("好", role: .cancel) {
                    let diff = pendingDiff
                    pendingDiff = nil
                    guard let diff, !diff.isEmpty else { return }
                    Task { @MainActor in
                        // 等系统弹窗完全收起后再呈现变化抽屉，避免两个 presentation 竞争
                        try? await Task.sleep(for: .milliseconds(500))
                        diffForSheet = diff
                        showDiff = true
                    }
                }
            } message: {
                Text(resultMessage)
            }
            .sheet(isPresented: $showDiff, onDismiss: { diffDetent = .medium }) {
                if let diff = diffForSheet {
                    RefreshDiffSheet(diff: diff) { showDiff = false }
                        .presentationDetents([.medium, .large], selection: $diffDetent)
                        .presentationDragIndicator(.visible)
                        .onAppear { diffDetent = .medium }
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
                case .accountManagement:
                    AccountManagementView(flow: flow)
                        .environmentObject(searchNav)
                case .ecardQueryMode:
                    EcardLoginView(initialMode: nil, embeddedInNavigation: true)
                case .detailedSettings:
                    DetailedSettingsView()
                        .environmentObject(searchNav)
                case .courseAppearance:
                    CourseAppearanceView()
                        .environmentObject(searchNav)
                case .studentLevelCardSettings:
                    StudentLevelCardSettingsView()
                        .environmentObject(searchNav)
                case .widgetSettings:
                    WidgetSettingsView()
                        .environmentObject(searchNav)
                case .helpFeedback:
                    HelpFeedbackView(flow: flow)
                        .environmentObject(searchNav)
                case .contactUs:
                    ContactUsView(flow: flow)
                        .environmentObject(searchNav)
                case .versionInfo:
                    VersionInfoView()
                        .environmentObject(searchNav)
                case .featureIntro:
                    FeatureIntroListView()
                case .privacyNotice:
                    PrivacyNoticeView()
                }
            }
        }
        .environmentObject(searchNav)
        .task(id: session.isLoggedIn) {
            if session.isLoggedIn {
                await store.loadProfileIfNeeded()
            }
        }
    }

    // MARK: - 全局搜索面板

    /// 固定尺寸的顶栏容器：外框尺寸永不变化，彻底避免 UINavigationBar 每帧重排导致的掉帧卡顿
    private var mineHeaderBar: some View {
        let barWidth = max(280, UIScreen.main.bounds.width - 32)
        return ZStack(alignment: .trailing) {
            HStack {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let greeting = StudentGreeting.make(
                        studentName: model.timetable?.studentName,
                        date: context.date
                    )
                    Text(greeting.text)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 44)
            }
            .opacity(isSearching ? 0 : 1)
            .allowsHitTesting(!isSearching)

            ZStack(alignment: .trailing) {
                // 仅让纯胶囊背景做宽高动画（不参与 TextField 重排，交给 CoreAnimation 渲染）
                Capsule()
                    .fill(Color(.secondarySystemGroupedBackground))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.06), radius: 6, x: 0, y: 2)
                    .frame(width: isSearching ? barWidth : 36, height: isSearching ? 42 : 36)

                // 未展开时的静态放大镜图标
                Image(systemName: "magnifyingglass")
                    .renderingMode(.template)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .label))
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
                    .opacity(isSearching ? 0 : 1)
                    .allowsHitTesting(!isSearching)
                    .onTapGesture { openSearch() }

                // 展开后的固定宽度输入栏（TextField 宽度恒定不变，避免动画期间触发 UIKit 重排）
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .renderingMode(.template)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(uiColor: .secondaryLabel))

                    TextField("搜索设置与功能", text: $searchQuery)
                        .font(.body)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .submitLabel(.search)
                        .focused($searchFieldFocused)
                        .onSubmit {
                            let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                searchHistory = MineSearchHistory.record(trimmed)
                            }
                        }

                    Button {
                        closeSearch()
                    } label: {
                        Image(systemName: "xmark")
                            .renderingMode(.template)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭搜索")
                }
                .padding(.horizontal, 14)
                .frame(width: barWidth, height: 42)
                .opacity(isSearching ? 1 : 0)
                .allowsHitTesting(isSearching)
            }
        }
        .frame(width: barWidth, height: 42)
    }

    private func openSearch() {
        searchHistory = MineSearchHistory.load()
        withAnimation(.easeOut(duration: 0.20)) {
            isSearching = true
        }
        Task { @MainActor in
            // 等 200ms 胶囊扩张完全落定后再唤醒键盘，避免第三方输入法进程 IPC 在动画中途抢占主线程导致抽帧
            try? await Task.sleep(for: .milliseconds(220))
            guard isSearching else { return }
            searchFieldFocused = true
        }
    }

    private func closeSearch() {
        searchFieldFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task { @MainActor in
            // 先让键盘启动原生下滑收起动画，再收起搜索框，避免键盘生硬闪退
            try? await Task.sleep(for: .milliseconds(70))
            withAnimation(.easeOut(duration: 0.20)) {
                isSearching = false
                searchQuery = ""
            }
        }
    }

    private func navigateToSearchEntry(_ entry: MineSearchEntry) {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            searchHistory = MineSearchHistory.record(trimmed)
        }
        searchFieldFocused = false
        isSearching = false
        searchQuery = ""

        var nextPath = NavigationPath()
        for dest in entry.route {
            nextPath.append(dest)
        }
        path = nextPath
        searchNav.focus(anchor: entry.anchor, expandNotifyDetail: entry.expandNotifyDetail)
    }

    @ViewBuilder
    private var mineSearchPanel: some View {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if searchHistory.isEmpty {
                Color.clear
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("近期搜索")
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Spacer()
                            Button("清除") {
                                MineSearchHistory.clear()
                                searchHistory = []
                            }
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 10)

                        Divider()

                        ForEach(searchHistory, id: \.self) { term in
                            Button {
                                searchHistory = MineSearchHistory.record(term)
                                searchQuery = term
                                searchFieldFocused = true
                            } label: {
                                HStack {
                                    Text(term)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "arrow.up.left")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Divider()
                                .padding(.leading, 16)
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
        } else {
            let results = MineSearchIndex.search(trimmed)
            if results.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text("没有找到「\(trimmed)」相关设置")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(results) { match in
                            Button {
                                navigateToSearchEntry(match.entry)
                            } label: {
                                HStack(spacing: 12) {
                                    if let symbol = match.entry.symbol {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(Color.accentColor.opacity(0.12))
                                                .frame(width: 32, height: 32)
                                            Image(systemName: symbol)
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(MineSearchIndex.highlightedText(match.entry.title, query: trimmed))
                                            .font(.subheadline.weight(.semibold))
                                        Text(MineSearchIndex.highlightedText(match.entry.breadcrumb, query: trimmed, baseColor: .secondary))
                                            .font(.caption)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Divider()
                                .padding(.leading, 16)
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    // MARK: - 置顶：账号管理入口

    private var accountEntrySection: some View {
        Section {
            NavigationLink(value: MineDestination.accountManagement) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.accentColor.opacity(0.14))
                            .frame(width: 38, height: 38)
                        Image(systemName: MinePageRegistry.account.symbol ?? "person.2.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(MinePageRegistry.account.title)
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
            } else {
                LabeledContent("本学期", value: "未同步")
                LabeledContent("上次更新", value: "未同步")
            }
        }
    }

    private var refreshAllAcademicButton: some View {
        Button {
            Task { await refreshAllAcademic() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.clockwise")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                if refreshingAllAcademic || model.busy || model.gradesBusy || model.examsBusy {
                    ProgressView()
                    Text("正在同步教务数据")
                        .foregroundStyle(Color.accentColor)
                } else if model.silentRefreshing {
                    Text("正在后台更新")
                        .foregroundStyle(.secondary)
                } else {
                    Text("刷新教务数据")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .opacity((refreshingAllAcademic || model.isRefreshing || model.gradesBusy || model.examsBusy) ? 0.45 : 1)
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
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
                Label(MinePageRegistry.settings.title,
                      systemImage: MinePageRegistry.settings.symbol ?? "gearshape")
            }

            NavigationLink(value: MineDestination.helpFeedback) {
                Label(MinePageRegistry.help.title,
                      systemImage: MinePageRegistry.help.symbol ?? "questionmark.circle")
            }

            NavigationLink(value: MineDestination.versionInfo) {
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
                    Label(MinePageRegistry.about.title,
                          systemImage: MinePageRegistry.about.symbol ?? "info.circle")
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
    @EnvironmentObject private var searchNav: MineSearchNavigator
    @ObservedObject private var ecard = EcardStore.shared

    @ObservedObject var flow: ShowerFlow

    @State private var showJwxtLogin = false
    @State private var showJwxtLogout = false
    @State private var showQuzhiLogin = false
    @State private var showQuzhiLogout = false
    @State private var showRoomAlert = false
    @State private var roomDraft = ""

    private var canLogoutQuzhi: Bool {
        flow.activeOrder == nil && flow.restoredOrders.isEmpty && !flow.controlBusy
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                jwxtAccountSection
                quzhiAccountSection
                ecardAccountSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle(MinePageRegistry.account.title)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: searchNav.revision) {
                guard let anchor = searchNav.targetAnchor, anchor.hasPrefix("acct_") else { return }
                try? await Task.sleep(for: .milliseconds(180))
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(anchor, anchor: .center)
                }
                searchNav.triggerHighlight(for: anchor)
            }
        }
        .sheet(isPresented: $showJwxtLogin) { JwxtLoginView() }
        .sheet(isPresented: $showQuzhiLogin) { QuzhiLoginView() }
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
        Section(AccountRegistry.jwxt.title) {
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
                    Label("登录教务账号", systemImage: AccountRegistry.jwxt.symbol ?? "person.badge.key")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .mineSearchAnchor(AccountRegistry.jwxt.uiAnchor, nav: searchNav)
            }
        }
        .id(AccountRegistry.jwxt.uiAnchor)
    }

    private var quzhiAccountSection: some View {
        Section(AccountRegistry.quzhi.title) {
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
                    Label("登录趣智校园", systemImage: AccountRegistry.quzhi.symbol ?? "drop.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .mineSearchAnchor(AccountRegistry.quzhi.uiAnchor, nav: searchNav)
            }
        }
        .id(AccountRegistry.quzhi.uiAnchor)
    }

    private var ecardAccountSection: some View {
        Section("缴费一卡通账号") {
            NavigationLink(value: MineDestination.ecardQueryMode) {
                LabeledContent(AccountRegistry.ecardMode.title,
                               value: ecard.queryMode == .publicQuery ? "免登录" : "登录查询")
            }
            .mineSearchAnchor(AccountRegistry.ecardMode.uiAnchor, nav: searchNav)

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
                    Text(AccountRegistry.ecardRoom.title)
                        .foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)
            .mineSearchAnchor(AccountRegistry.ecardRoom.uiAnchor, nav: searchNav)
        }
    }
}

// MARK: - 详细设置统一注册表（页面行 + 搜索索引唯一数据源）

private enum DetailedSettingID: String {
    case firstWeek = "set_first_week"
    case silentTimetable = "set_silent_timetable"
    case silentBalance = "set_silent_balance"
    case silentElectricity = "set_silent_electricity"
    case appearance = "set_appearance"
    case trend = "set_trend"
    case courseAppearance = "set_course_appearance"
    case levelCard = "set_level_card"
    case widgets = "set_widgets"
    case notify = "set_notify"
    case liveActivity = "set_live_activity"
}

private struct DetailedSettingItem: Identifiable {
    let id: DetailedSettingID
    /// 页面上显示的行标题
    let title: String
    /// 搜索结果标题；nil 时复用页面标题（如静默刷新项需要补充说明）
    var searchTitle: String? = nil
    /// 复用设置行自身的图标，页面行和搜索结果共用
    let icon: String?
    let keywords: [String]
    let route: [MineDestination]
    var subpageTitle: String? = nil
    var expandNotifyDetail: Bool = false

    var searchDisplayTitle: String { searchTitle ?? title }
}

private struct DetailedSettingSection: Identifiable {
    let title: String
    var footer: String? = nil
    let items: [DetailedSettingItem]
    var id: String { title }
}

private enum DetailedSettingsRegistry {
    static let sections: [DetailedSettingSection] = [
        DetailedSettingSection(title: "课表设置", items: [
            DetailedSettingItem(
                id: .firstWeek,
                title: "第一周周一",
                icon: "calendar.badge.clock",
                keywords: ["开学", "周次", "学期", "课表设置", "校准"],
                route: [.detailedSettings]
            )
        ]),
        DetailedSettingSection(title: "打开时静默刷新", footer: "关闭后只能手动刷新", items: [
            DetailedSettingItem(
                id: .silentTimetable,
                title: "教务课程表",
                searchTitle: "教务课程表（打开时静默刷新）",
                icon: "calendar",
                keywords: ["静默刷新", "自动刷新", "课表"],
                route: [.detailedSettings]
            ),
            DetailedSettingItem(
                id: .silentBalance,
                title: "趣智校园余额",
                searchTitle: "趣智校园余额（打开时静默刷新）",
                icon: "drop.fill",
                keywords: ["静默刷新", "自动刷新", "余额", "洗刷刷"],
                route: [.detailedSettings]
            ),
            DetailedSettingItem(
                id: .silentElectricity,
                title: "宿舍电费",
                searchTitle: "宿舍电费（打开时静默刷新）",
                icon: "bolt.fill",
                keywords: ["静默刷新", "自动刷新", "电费", "电量"],
                route: [.detailedSettings]
            )
        ]),
        DetailedSettingSection(title: "外观与个性化", items: [
            DetailedSettingItem(
                id: .appearance,
                title: "外观主题",
                icon: "circle.lefthalf.filled",
                keywords: ["主题", "深色", "浅色", "暗黑", "跟随系统", "夜间模式"],
                route: [.detailedSettings]
            ),
            DetailedSettingItem(
                id: .trend,
                title: "显示洗浴消费趋势",
                icon: "chart.xyaxis.line",
                keywords: ["消费趋势", "洗浴", "折线图", "统计", "账单"],
                route: [.detailedSettings]
            ),
            DetailedSettingItem(
                id: .courseAppearance,
                title: "课表",
                icon: "calendar",
                keywords: ["课表", "课程颜色", "课程备注", "教室备注", "备注", "改色", "调色盘"],
                route: [.detailedSettings, .courseAppearance],
                subpageTitle: "课表"
            ),
            DetailedSettingItem(
                id: .levelCard,
                title: "学生等级卡",
                icon: "person.text.rectangle",
                keywords: ["等级卡", "会员卡", "3D卡片", "白银", "浅金", "深金", "Lv1", "Lv2", "Lv3"],
                route: [.detailedSettings, .studentLevelCardSettings],
                subpageTitle: "学生等级卡"
            ),
            DetailedSettingItem(
                id: .widgets,
                title: "小组件",
                icon: "square.grid.2x2",
                keywords: ["桌面小组件", "挂件", "自定义背景", "文字颜色", "添加小组件"],
                route: [.detailedSettings, .widgetSettings],
                subpageTitle: "小组件"
            )
        ]),
        DetailedSettingSection(title: "通知与实时活动", items: [
            DetailedSettingItem(
                id: .notify,
                title: "用水状态通知",
                icon: nil,
                keywords: ["通知", "推送", "用水", "计时"],
                route: [.detailedSettings]
            ),
            DetailedSettingItem(
                id: .liveActivity,
                title: "实时活动（灵动岛）",
                icon: nil,
                keywords: ["灵动岛", "实时活动", "锁屏", "岛"],
                route: [.detailedSettings],
                subpageTitle: "详细设置",
                expandNotifyDetail: true
            )
        ])
    ]

    static let allItems: [DetailedSettingItem] = sections.flatMap(\.items)

    static func item(_ id: DetailedSettingID) -> DetailedSettingItem {
        allItems.first { $0.id == id } ?? allItems[0]
    }

    static var searchEntries: [MineSearchEntry] {
        sections.flatMap { section in
            section.items.map { item in
                let breadcrumb = "我的 › 详细设置 › \(section.title)"
                    + (item.subpageTitle.map { " › \($0)" } ?? "")
                return MineSearchEntry(
                    id: item.id.rawValue,
                    title: item.searchDisplayTitle,
                    breadcrumb: breadcrumb,
                    keywords: item.keywords,
                    symbol: item.icon,
                    route: item.route,
                    anchor: item.route.count > 1 ? nil : item.id.rawValue,
                    expandNotifyDetail: item.expandNotifyDetail
                )
            }
        }
    }
}

// MARK: - 「我的」全页统一注册表（页面行 + 搜索索引唯一数据源）

private struct MineRegistryRow: Identifiable {
    let id: String
    let title: String
    var searchTitle: String?
    let symbol: String?
    let keywords: [String]
    let route: [MineDestination]
    let anchor: String?
    let breadcrumb: String
    var pageAnchor: String?
    var expandNotifyDetail: Bool

    init(id: String,
         title: String,
         searchTitle: String? = nil,
         symbol: String? = nil,
         keywords: [String],
         route: [MineDestination],
         anchor: String? = nil,
         breadcrumb: String,
         pageAnchor: String? = nil,
         expandNotifyDetail: Bool = false) {
        self.id = id
        self.title = title
        self.searchTitle = searchTitle
        self.symbol = symbol
        self.keywords = keywords
        self.route = route
        self.anchor = anchor
        self.breadcrumb = breadcrumb
        self.pageAnchor = pageAnchor
        self.expandNotifyDetail = expandNotifyDetail
    }

    var entryTitle: String { searchTitle ?? title }
    var uiAnchor: String { pageAnchor ?? anchor ?? id }

    var searchEntry: MineSearchEntry {
        MineSearchEntry(
            id: id,
            title: entryTitle,
            breadcrumb: breadcrumb,
            keywords: keywords,
            symbol: symbol,
            route: route,
            anchor: anchor,
            expandNotifyDetail: expandNotifyDetail
        )
    }
}

private enum MinePageRegistry {
    static let account = MineRegistryRow(
        id: "p_account", title: "账号管理", symbol: "person.2.fill",
        keywords: ["账号", "登录", "退出", "切换账号"],
        route: [.accountManagement], breadcrumb: "我的 › 账号管理"
    )
    static let settings = MineRegistryRow(
        id: "p_settings", title: "详细设置", symbol: "gearshape",
        keywords: ["设置", "偏好", "配置"],
        route: [.detailedSettings], breadcrumb: "我的 › 详细设置"
    )
    static let help = MineRegistryRow(
        id: "p_help", title: "帮助与反馈", symbol: "questionmark.circle",
        keywords: ["帮助", "反馈", "问题", "排查"],
        route: [.helpFeedback], breadcrumb: "我的 › 帮助与反馈"
    )
    static let about = MineRegistryRow(
        id: "p_about", title: "关于上了个学", symbol: "info.circle",
        keywords: ["关于", "版本", "作者"],
        route: [.versionInfo], breadcrumb: "我的 › 关于上了个学"
    )
    static let pages = [account, settings, help, about]
}

private enum AccountRegistry {
    static let jwxt = MineRegistryRow(
        id: "i_jwxt", title: "教务系统账号", symbol: "person.badge.key",
        keywords: ["教务", "课表", "学号", "班级", "记住密码", "登录教务"],
        route: [.accountManagement], anchor: "acct_jwxt", breadcrumb: "我的 › 账号管理"
    )
    static let quzhi = MineRegistryRow(
        id: "i_quzhi", title: "趣智校园账号", symbol: "drop.circle",
        keywords: ["趣智", "洗刷刷", "洗澡", "热水器", "手机号"],
        route: [.accountManagement], anchor: "acct_quzhi", breadcrumb: "我的 › 账号管理"
    )
    static let ecardMode = MineRegistryRow(
        id: "i_ecard_mode", title: "查询方式", searchTitle: "缴费一卡通查询方式",
        symbol: nil, keywords: ["一卡通", "电费", "免登录", "登录查询", "查询方式"],
        route: [.accountManagement, .ecardQueryMode], anchor: nil,
        breadcrumb: "我的 › 账号管理 › 缴费一卡通", pageAnchor: "acct_ecard_mode"
    )
    static let ecardRoom = MineRegistryRow(
        id: "i_ecard_room", title: "宿舍号", symbol: nil,
        keywords: ["宿舍", "房号", "电费", "修改宿舍号"],
        route: [.accountManagement], anchor: "acct_ecard_room",
        breadcrumb: "我的 › 账号管理 › 缴费一卡通账号"
    )
    static let rows = [jwxt, quzhi, ecardMode, ecardRoom]
}

private enum LevelCardRegistry {
    static let toggle = MineRegistryRow(
        id: "i_level_card_toggle", title: "显示学生等级卡", symbol: nil,
        keywords: ["开关", "隐藏等级卡", "关闭等级卡", "3D卡片"],
        route: [.detailedSettings, .studentLevelCardSettings], anchor: "card_toggle",
        breadcrumb: "我的 › 详细设置 › 学生等级卡"
    )
    static let avatar = MineRegistryRow(
        id: "i_level_card_avatar", title: "更换人物图片", symbol: "photo.on.rectangle.angled",
        keywords: ["自定义人物", "动图", "GIF", "PNG", "头像", "立绘", "恢复默认"],
        route: [.detailedSettings, .studentLevelCardSettings], anchor: "card_avatar",
        breadcrumb: "我的 › 详细设置 › 学生等级卡"
    )
    static let rows = [toggle, avatar]
}

private enum WidgetRegistry {
    static let widgetRows: [MineRegistryRow] = WtsWidgetKind.allCases.map { kind in
        MineRegistryRow(
            id: widgetSearchID(for: kind),
            title: widgetSearchTitle(for: kind),
            symbol: kind.symbol,
            keywords: widgetKeywords(for: kind),
            route: [.detailedSettings, .widgetSettings],
            anchor: "widget_\(kind.rawValue)",
            breadcrumb: "我的 › 详细设置 › 小组件"
        )
    }
    static let rowByKind: [WtsWidgetKind: MineRegistryRow] = Dictionary(
        uniqueKeysWithValues: zip(WtsWidgetKind.allCases, widgetRows)
    )
    static let express = MineRegistryRow(
        id: "i_w_express", title: "快递取件快捷指令", symbol: "shippingbox.fill",
        keywords: ["快递", "取件", "快捷指令", "拼多多", "添加桌面"],
        route: [.detailedSettings, .widgetSettings], anchor: "widget_express_shortcut",
        breadcrumb: "我的 › 详细设置 › 小组件"
    )
    static let mode = MineRegistryRow(
        id: "i_w_mode", title: "小号课表显示模式", symbol: nil,
        keywords: ["课表小组件显示", "智能切换", "始终下节课", "精简列表"],
        route: [.detailedSettings, .widgetSettings], anchor: "widget_mode",
        breadcrumb: "我的 › 详细设置 › 小组件 › 课表小组件显示"
    )
    static let rows = [express, mode]

    static func row(for kind: WtsWidgetKind) -> MineRegistryRow {
        rowByKind[kind] ?? widgetRows[0]
    }

    static var searchEntries: [MineSearchEntry] {
        (widgetRows + rows).map(\.searchEntry)
    }

    private static func widgetSearchID(for kind: WtsWidgetKind) -> String {
        switch kind {
        case .kcbSmall: return "i_w_kcb_s"
        case .kcbMedium: return "i_w_kcb_m"
        case .electricity: return "i_w_elec"
        case .showerCompact: return "i_w_shower_s"
        case .showerMulti: return "i_w_shower_m"
        }
    }

    private static func widgetSearchTitle(for kind: WtsWidgetKind) -> String {
        switch kind {
        case .kcbSmall, .kcbMedium: return kind.displayName
        case .electricity, .showerCompact, .showerMulti: return "\(kind.displayName)（小组件）"
        }
    }

    private static func widgetKeywords(for kind: WtsWidgetKind) -> [String] {
        switch kind {
        case .kcbSmall: return ["课表小组件", "2x2", "自定义背景", "文字颜色"]
        case .kcbMedium: return ["课表小组件", "4x2", "中号", "自定义背景"]
        case .electricity: return ["电费小组件", "电量", "2x2", "自定义背景"]
        case .showerCompact: return ["洗刷刷", "开阀", "热水器", "2x2", "自定义背景"]
        case .showerMulti: return ["洗刷刷", "余额", "账单", "4x2", "自定义背景"]
        }
    }
}

private enum HelpRegistry {
    static let logs = MineRegistryRow(
        id: "i_logs", title: "运行日志", symbol: "doc.text",
        keywords: ["日志", "导出", "报错", "wtslog"],
        route: [.helpFeedback], anchor: "help_logs", breadcrumb: "我的 › 帮助与反馈"
    )
    static let contact = MineRegistryRow(
        id: "p_contact", title: "联系我们", symbol: "envelope.open",
        keywords: ["联系", "开发者", "微信", "邮箱"],
        route: [.helpFeedback, .contactUs], anchor: nil,
        breadcrumb: "我的 › 帮助与反馈 › 联系我们", pageAnchor: "help_contact"
    )
    static let rows = [logs, contact]
}

private enum ContactRegistry {
    static let wechat = MineRegistryRow(
        id: "i_wechat", title: "微信二维码", symbol: nil,
        keywords: ["微信", "扫码", "反馈", "联系开发者"],
        route: [.helpFeedback, .contactUs], anchor: "contact_wechat",
        breadcrumb: "我的 › 帮助与反馈 › 联系我们"
    )
    static let email = MineRegistryRow(
        id: "i_email", title: "发送邮件", symbol: "envelope",
        keywords: ["邮箱", "邮件", "email", "反馈"],
        route: [.helpFeedback, .contactUs], anchor: "contact_email",
        breadcrumb: "我的 › 帮助与反馈 › 联系我们"
    )
    static let rows = [wechat, email]
}

private enum AboutRegistry {
    static let version = MineRegistryRow(
        id: "i_version", title: "当前版本", symbol: nil,
        keywords: ["版本号", "build"],
        route: [.versionInfo], anchor: "about_version",
        breadcrumb: "我的 › 关于上了个学 › 应用信息"
    )
    static let featureIntro = MineRegistryRow(
        id: "p_feature_intro", title: "功能介绍", symbol: nil,
        keywords: ["历史版本", "更新日志", "更新说明", "版本记录"],
        route: [.versionInfo, .featureIntro], anchor: nil,
        breadcrumb: "我的 › 关于上了个学 › 功能介绍", pageAnchor: "about_feature_intro"
    )
    static let privacy = MineRegistryRow(
        id: "p_privacy", title: "隐私说明", symbol: nil,
        keywords: ["隐私", "权限", "清单", "免责", "开源"],
        route: [.versionInfo, .privacyNotice], anchor: nil,
        breadcrumb: "我的 › 关于上了个学 › 隐私说明", pageAnchor: "about_privacy"
    )
    static let star = MineRegistryRow(
        id: "i_star", title: "为 App 点颗星", symbol: nil,
        keywords: ["GitHub", "Star", "点星", "开源仓库"],
        route: [.versionInfo], anchor: "about_star",
        breadcrumb: "我的 › 关于上了个学 › 应用信息"
    )
    static let checkUpdate = MineRegistryRow(
        id: "i_check_update", title: "检查更新", symbol: "arrow.triangle.2.circlepath",
        keywords: ["更新", "新版本", "升级", "下载"],
        route: [.versionInfo], anchor: "about_check_update",
        breadcrumb: "我的 › 关于上了个学"
    )
    static let rows = [version, featureIntro, privacy, star, checkUpdate]
}

private enum MineSearchRegistry {
    static var searchEntries: [MineSearchEntry] {
        MinePageRegistry.pages.map(\.searchEntry)
            + AccountRegistry.rows.map(\.searchEntry)
            + DetailedSettingsRegistry.searchEntries
            + LevelCardRegistry.rows.map(\.searchEntry)
            + WidgetRegistry.searchEntries
            + HelpRegistry.rows.map(\.searchEntry)
            + ContactRegistry.rows.map(\.searchEntry)
            + AboutRegistry.rows.map(\.searchEntry)
    }
}

// MARK: - 详细设置二级页

private struct DetailedSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var searchNav: MineSearchNavigator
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
        ScrollViewReader { proxy in
            List {
                ForEach(DetailedSettingsRegistry.sections) { section in
                    if section.title != "课表设置" || model.timetable != nil {
                        Section {
                            ForEach(section.items.filter { $0.id != .liveActivity }) { item in
                                detailedSettingRow(item)
                            }
                            if section.items.contains(where: { $0.id == .liveActivity }) {
                                notifyExtraContent
                            }
                        } header: {
                            Text(section.title)
                        } footer: {
                            if let footer = section.footer {
                                Text(footer)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("详细设置")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: searchNav.revision) {
                guard let anchor = searchNav.targetAnchor, anchor.hasPrefix("set_") else { return }
                var resolvedAnchor = anchor
                if searchNav.expandNotifyDetail {
                    if notifyEnabled {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            notifyDetailExpanded = true
                        }
                    } else {
                        resolvedAnchor = "set_notify"
                        AppToastCenter.shared.show("请先开启「用水状态通知」再展开详细设置")
                    }
                }
                try? await Task.sleep(for: .milliseconds(220))
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(resolvedAnchor, anchor: .center)
                }
                searchNav.triggerHighlight(for: resolvedAnchor)
            }
        }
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
    private func detailedSettingRow(_ item: DetailedSettingItem) -> some View {
        switch item.id {
        case .firstWeek:
            Button {
                showFirstWeek = true
            } label: {
                LabeledContent {
                    HStack(spacing: 6) {
                        Text(model.hasFirstMondayOverride ? "手动" : "自动")
                            .foregroundStyle(Color.secondary)
                        if model.hasFirstMondayOverride, let timetable = model.timetable {
                            Text(timetable.firstMonday.formatted(.dateTime.year().month().day()))
                                .foregroundStyle(Color.secondary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.icon ?? "calendar.badge.clock")
                            .foregroundStyle(Color.accentColor)
                        Text(item.title)
                            .foregroundStyle(Color.primary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .mineSearchAnchor(item.id.rawValue, nav: searchNav)

        case .silentTimetable:
            Toggle(isOn: Binding(
                get: { model.silentRefreshEnabled },
                set: { model.update(silentRefreshEnabled: $0) }
            )) {
                settingLabel(item)
            }
            .mineSearchAnchor(item.id.rawValue, nav: searchNav)

        case .silentBalance:
            Toggle(isOn: $balanceSilentEnabled) {
                settingLabel(item)
            }
            .onChange(of: balanceSilentEnabled) { _, value in
                Prefs.silentRefreshBalance = value
            }
            .mineSearchAnchor(item.id.rawValue, nav: searchNav)

        case .silentElectricity:
            Toggle(isOn: Binding(
                get: { ecard.silentRefreshEnabled },
                set: { ecard.setSilentRefreshEnabled($0) }
            )) {
                settingLabel(item)
            }
            .mineSearchAnchor(item.id.rawValue, nav: searchNav)

        case .appearance:
            Picker(selection: Binding(
                get: { model.appearance },
                set: { model.update(appearance: $0) }
            )) {
                ForEach(AppAppearance.allCases) { item in
                    Label(item.label, systemImage: item.symbol).tag(item)
                }
            } label: {
                settingLabel(item)
            }
            .mineSearchAnchor(item.id.rawValue, nav: searchNav)

        case .trend:
            Toggle(isOn: $trendEnabled) {
                settingLabel(item)
            }
            .onChange(of: trendEnabled) { _, v in Prefs.trendEnabled = v }
            .mineSearchAnchor(item.id.rawValue, nav: searchNav)

        case .courseAppearance, .levelCard, .widgets:
            if let destination = item.route.last {
                NavigationLink(value: destination) {
                    settingLabel(item)
                }
                .mineSearchAnchor(item.id.rawValue, nav: searchNav)
            }

        case .notify:
            Toggle(isOn: $notifyEnabled) {
                settingLabel(item)
            }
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
            .mineSearchAnchor(item.id.rawValue, nav: searchNav)

        case .liveActivity:
            Toggle(isOn: $liveActivityEnabled) {
                settingLabel(item)
            }
            .onChange(of: liveActivityEnabled) { _, v in
                Prefs.liveActivityEnabled = v
                if !v {
                    ShowerActivityManager.shared.endAll()
                }
            }
            .mineSearchAnchor(item.id.rawValue, nav: searchNav)
        }
    }

    @ViewBuilder
    private func settingLabel(_ item: DetailedSettingItem) -> some View {
        if let icon = item.icon {
            Label(item.title, systemImage: icon)
        } else {
            Text(item.title)
        }
    }

    @ViewBuilder
    private var notifyExtraContent: some View {
        if notifyEnabled {
            if let error = notifications.authorizationError {
                Text(error).font(.caption).foregroundStyle(colors.danger)
            }
            if notifications.permissionDenied || notifications.authorizationError != nil {
                Button("前往系统设置开启通知") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            }
            DisclosureGroup("详细设置", isExpanded: $notifyDetailExpanded) {
                detailedSettingRow(DetailedSettingsRegistry.item(.liveActivity))
            }
        }
    }
}

// MARK: - 帮助与反馈二级页

private struct HelpFeedbackView: View {
    @EnvironmentObject private var presentation: UserPresentation
    @EnvironmentObject private var searchNav: MineSearchNavigator
    @ObservedObject var flow: ShowerFlow

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    Button {
                        presentation.page = .log
                    } label: {
                        HStack {
                            Label(HelpRegistry.logs.title,
                                  systemImage: HelpRegistry.logs.symbol ?? "doc.text")
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .mineSearchAnchor(HelpRegistry.logs.uiAnchor, nav: searchNav)

                    NavigationLink(value: MineDestination.contactUs) {
                        Label(HelpRegistry.contact.title,
                              systemImage: HelpRegistry.contact.symbol ?? "envelope.open")
                    }
                    .mineSearchAnchor(HelpRegistry.contact.uiAnchor, nav: searchNav)
                } footer: {
                    Text("遇到问题时，可先进入「运行日志」导出脱敏日志文件，再通过「联系我们」发送给开发者排查。")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(MinePageRegistry.help.title)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: searchNav.revision) {
                guard let anchor = searchNav.targetAnchor, anchor.hasPrefix("help_") else { return }
                try? await Task.sleep(for: .milliseconds(180))
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(anchor, anchor: .center)
                }
                searchNav.triggerHighlight(for: anchor)
            }
        }
    }
}

// MARK: - 联系我们三级页

private struct ContactUsView: View {
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var searchNav: MineSearchNavigator
    @ObservedObject var flow: ShowerFlow

    private let qrCodeURL = URL(string: "https://ttan-tpo.oss-cn-shenzhen.aliyuncs.com/wechatqrcodeJPG")!
    private let emailAddress = "ttandev@126.com"

    var body: some View {
        ScrollViewReader { proxy in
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
                    .mineSearchAnchor(ContactRegistry.wechat.uiAnchor, nav: searchNav)
                } header: {
                    Text(ContactRegistry.wechat.title)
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
                            Label(ContactRegistry.email.title,
                                  systemImage: ContactRegistry.email.symbol ?? "envelope")
                                .foregroundStyle(.primary)
                        }
                    }
                    .mineSearchAnchor(ContactRegistry.email.uiAnchor, nav: searchNav)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("联系我们")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: searchNav.revision) {
                guard let anchor = searchNav.targetAnchor, anchor.hasPrefix("contact_") else { return }
                try? await Task.sleep(for: .milliseconds(180))
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(anchor, anchor: .center)
                }
                searchNav.triggerHighlight(for: anchor)
            }
        }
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
    @EnvironmentObject private var searchNav: MineSearchNavigator
    @ObservedObject private var updateMonitor = AppUpdateMonitor.shared

    @State private var checking = false
    @State private var updateAlertTitle = ""
    @State private var updateAlertMessage = ""
    @State private var releasePageURL: URL?
    @State private var showUpdateAlert = false

    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.7.1"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "18"
    }

    var body: some View {
        ScrollViewReader { proxy in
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
                    LabeledContent(AboutRegistry.version.title, value: "v\(shortVersion)")
                        .mineSearchAnchor(AboutRegistry.version.uiAnchor, nav: searchNav)
                    NavigationLink(value: MineDestination.featureIntro) {
                        Text(AboutRegistry.featureIntro.title)
                    }
                    .mineSearchAnchor(AboutRegistry.featureIntro.uiAnchor, nav: searchNav)
                    NavigationLink(value: MineDestination.privacyNotice) {
                        Text(AboutRegistry.privacy.title)
                    }
                    .mineSearchAnchor(AboutRegistry.privacy.uiAnchor, nav: searchNav)
                    Button {
                        openURL(AppUpdateMonitor.repoURL)
                    } label: {
                        HStack {
                            Text(AboutRegistry.star.title)
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .mineSearchAnchor(AboutRegistry.star.uiAnchor, nav: searchNav)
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
                            Label(AboutRegistry.checkUpdate.title,
                                  systemImage: AboutRegistry.checkUpdate.symbol ?? "arrow.triangle.2.circlepath")
                            Spacer()
                            if checking {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(checking)
                    .mineSearchAnchor(AboutRegistry.checkUpdate.uiAnchor, nav: searchNav)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(MinePageRegistry.about.title)
            .navigationBarTitleDisplayMode(.inline)
            .task(id: searchNav.revision) {
                guard let anchor = searchNav.targetAnchor, anchor.hasPrefix("about_") else { return }
                try? await Task.sleep(for: .milliseconds(180))
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(anchor, anchor: .center)
                }
                searchNav.triggerHighlight(for: anchor)
            }
        }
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
            Section("一、个人信息收集与存储清单") {
                privacyRow(
                    title: "教务系统凭证（学号、密码）",
                    detail: "用途：直连学校教务系统同步课表、成绩与考试安排。\n存储方式：使用系统钥匙串（Keychain）加密保存于本机，不上传开发者服务器；退出登录或关闭「记住密码」后立即清除。"
                )
                privacyRow(
                    title: "趣智校园凭证（手机号、登录令牌）",
                    detail: "用途：直连趣智校园服务查询余额、账单及控制校园热水设备。\n存储方式：加密保存于本机钥匙串，不上传开发者服务器；退出登录后立即清除。"
                )
                privacyRow(
                    title: "缴费一卡通信息（学号、密码、宿舍号）",
                    detail: "用途：登录模式下直连学校缴费一卡通系统查询电量；免登录模式下仅提交用户填写的宿舍号以查询剩余电量，不关联个人学号或身份信息。"
                )
            }

            Section("二、系统权限申请与使用清单") {
                privacyRow(
                    title: "蓝牙权限",
                    detail: "触发场景：搜索、连接与控制蓝牙水表时。\n用途：近场发现设备并下发开/关阀与结算指令，不用于位置追踪。"
                )
                privacyRow(
                    title: "相机权限",
                    detail: "触发场景：使用「扫码绑定设备」功能时。\n用途：识别水控设备二维码，不拍摄或留存任何图像。"
                )
                privacyRow(
                    title: "相册访问权限",
                    detail: "触发场景：自定义桌面小组件背景图时。\n用途：仅读取用户单次主动选取的图片并压缩存至本机应用沙盒，不读取其余相册内容。"
                )
                privacyRow(
                    title: "通知权限",
                    detail: "触发场景：开启「用水状态通知」时。\n用途：展示用水计时提醒与快捷关阀入口。"
                )
            }

            Section("三、第三方服务与网络请求清单") {
                privacyRow(
                    title: "学校教务系统 / 缴费一卡通 / 趣智校园",
                    detail: "由本机直接向对应服务发起请求，本应用不设中转服务器，不留存任何账号密码或交易凭证。"
                )
                privacyRow(
                    title: "免登录电费查询网关",
                    detail: "仅在用户主动选择「免登录查询」模式时，向公开查询节点提交宿舍号以获取剩余电量读数，不包含任何个人身份信息。"
                )
                privacyRow(
                    title: "GitHub Releases（版本检查与功能介绍）",
                    detail: "用于检测新版本与拉取各版本公开更新说明。iOS 端仅提示更新，不自动下载安装包。"
                )
                privacyRow(
                    title: "桌面小组件与本地日志",
                    detail: "桌面小组件仅读取本机 App Group 内同步的课表、电量与设备快照，不存储账号密码；运行日志仅保存在本机，仅在用户主动点击导出时由用户自行分享。"
                )
            }

            Section("四、免责与知识产权声明") {
                Text("1. 本应用为个人开发者制作的第三方校园效率工具，与学校官方、趣智校园、拼多多及其他任何第三方机构均无官方隶属、授权或合作关系，相关商标、品牌名称及服务权益均归原权利人所有。\n2. 本应用不提供任何代充值、代扣费或资金交易服务，所有课表、成绩、电量与用水计费结果均以对应官方系统为准。\n3. 本应用所使用的第三方开源组件及致谢详见项目 GitHub 仓库 README 说明。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                    .padding(.vertical, 2)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("隐私说明")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func privacyRow(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 功能介绍（按版本列出历史更新说明，最高展示至当前版本）

private struct FeatureIntroListView: View {
    @State private var items: [ReleaseHistoryItem] = AppUpdateMonitor.shared.loadCachedReleaseHistory()
    @State private var loading = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if items.isEmpty && loading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在加载更新记录…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty, let errorMessage {
                VStack(spacing: 12) {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("重试") {
                        Task { await loadHistory() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items) { item in
                    NavigationLink {
                        FeatureIntroDetailView(item: item)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            if !item.dateText.isEmpty {
                                Text(item.dateText)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    await loadHistory()
                }
            }
        }
        .navigationTitle("功能介绍")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadHistory()
        }
    }

    private func loadHistory() async {
        guard !loading else { return }
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            let latest = try await AppUpdateMonitor.shared.fetchReleaseHistory()
            items = latest
            if latest.isEmpty {
                errorMessage = "暂无可展示的版本更新记录"
            }
        } catch {
            if items.isEmpty {
                errorMessage = "加载失败，请检查网络后重试"
            }
        }
    }
}

private struct FeatureIntroDetailView: View {
    let item: ReleaseHistoryItem

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                    if !item.dateText.isEmpty {
                        Text(item.dateText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                Divider()

                if item.notes.isEmpty {
                    Text("该版本暂无更新说明")
                        .font(.body)
                        .foregroundStyle(.secondary)
                } else {
                    Text(item.notes)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineSpacing(6)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .navigationTitle("v\(item.version)")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 课表课程外观设置页（课程颜色 + 备注名）

private struct CourseAppearanceTarget: Identifiable {
    let id = UUID()
    let name: String

    init(name: String) {
        self.name = name
    }
}

private struct PendingCourseAliasSave {
    let courseName: String
    let displayName: String
    let roomAliases: [String: String]
}

private struct CourseAppearanceView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var editingTarget: CourseAppearanceTarget?
    @State private var pendingAliasSave: PendingCourseAliasSave?

    private var courseNames: [String] {
        guard let timetable = model.timetable else { return [] }
        return Array(Set(timetable.slots.map(\.name))).sorted()
    }

    var body: some View {
        Group {
            if let timetable = model.timetable, !courseNames.isEmpty {
                List {
                    Section {
                        ForEach(courseNames, id: \.self) { name in
                            courseRow(name, timetable: timetable)
                        }
                    } header: {
                        Text("课程")
                    } footer: {
                        Text("点击课程可修改格子颜色、课名备注与教室备注；备注会同步显示在课表和桌面小组件。")
                    }
                }
                .listStyle(.insetGrouped)
            } else {
                ContentUnavailableView {
                    Label("还没有课表", systemImage: "calendar")
                } description: {
                    Text("登录教务系统并同步课表后即可自定义课程颜色与备注")
                }
            }
        }
        .navigationTitle("课表")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingTarget, onDismiss: commitPendingAliases) { target in
            CourseCustomizationSheet(
                courseName: target.name,
                initial: model.customization(for: target.name),
                onCommitAliases: { displayName, roomAliases in
                    pendingAliasSave = PendingCourseAliasSave(
                        courseName: target.name,
                        displayName: displayName,
                        roomAliases: roomAliases
                    )
                }
            )
            .environmentObject(model)
            .id(target.id)
        }
    }

    private func commitPendingAliases() {
        guard let pending = pendingAliasSave else { return }
        pendingAliasSave = nil
        model.setCourseAliases(
            displayName: pending.displayName,
            roomAliases: pending.roomAliases,
            for: pending.courseName
        )
    }

    private func courseRow(_ name: String, timetable: Timetable) -> some View {
        let palette = CoursePalette(timetable: timetable)
        let custom = model.courseCustomizations[name]
        let color = custom?.colorHex.flatMap { WidgetStyleStore.color(fromHex: $0) }
            ?? palette.color(for: name, scheme: colorScheme)
        let details: [String] = {
            var result: [String] = []
            if let d = custom?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                result.append("课名备注：\(d)")
            }
            let aliases = custom?.normalizedRoomAliases ?? [:]
            if !aliases.isEmpty {
                let parts = aliases.keys.sorted().compactMap { aliases[$0] }
                result.append("教室备注：\(parts.joined(separator: "、"))")
            } else if let legacy = custom?.roomName?.trimmingCharacters(in: .whitespacesAndNewlines), !legacy.isEmpty {
                result.append("教室备注：\(legacy)")
            }
            return result
        }()
        return Button {
            editingTarget = CourseAppearanceTarget(name: name)
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(color)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.body)
                        .foregroundStyle(.primary)
                    if !details.isEmpty {
                        Text(details.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct CourseSheetTopBarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct CourseSheetPagesHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct CourseSheetSegmentedControl: View {
    let titles: [String]
    let selectedIndex: Int
    let onSelect: (Int) -> Void

    var body: some View {
        Picker(
            "",
            selection: Binding(
                get: { selectedIndex },
                set: { onSelect($0) }
            )
        ) {
            ForEach(titles.indices, id: \.self) { index in
                Text(titles[index]).tag(index)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

private struct CourseCustomizationSheet: View {
    let courseName: String
    let onCommitAliases: (String, [String: String]) -> Void

    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private enum SheetPage {
        case notes
        case color
    }

    private enum PickerPage {
        case wheel
        case grid
    }

    private static let paletteHues: [Double] = [0.0, 0.083, 0.15, 0.33, 0.50, 0.60, 0.76]
    private static let paletteShades: [Double] = [0.92, 0.84, 0.76, 0.68, 0.60, 0.52, 0.44]

    @State private var selectedPage: SheetPage = .notes
    @State private var pickerPage: PickerPage = .wheel
    @State private var displayName: String
    @State private var roomDrafts: [String: String] = [:]
    @State private var topBarHeight: CGFloat = 32
    @State private var didMeasureTopBar = false
    @State private var pagesHeight: CGFloat = 350
    @State private var didMeasurePages = false
    @State private var keyboardHeight: CGFloat = 0
    @State private var pickerHue: Double = 0
    @State private var pickerSaturation: Double = 0
    @State private var pickerBrightness: Double = 1
    @FocusState private var focusedField: String?

    private let paletteColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    init(courseName: String, initial: CourseCustomization, onCommitAliases: @escaping (String, [String: String]) -> Void) {
        self.courseName = courseName
        self.onCommitAliases = onCommitAliases
        _displayName = State(initialValue: initial.displayName ?? "")
    }

    private var custom: CourseCustomization {
        model.courseCustomizations[courseName] ?? CourseCustomization()
    }

    private var defaultColor: Color {
        CoursePalette(timetable: model.timetable).color(for: courseName, scheme: colorScheme)
    }

    private var effectiveColor: Color {
        if let hex = custom.colorHex, let color = WidgetStyleStore.color(fromHex: hex) {
            return color
        }
        return defaultColor
    }

    private var courseSlots: [ClassSlot] {
        model.timetable?.slots.filter { $0.name == courseName } ?? []
    }

    private var originalRooms: [String] {
        Array(Set(courseSlots.map(\.room).filter { !$0.isEmpty })).sorted()
    }

    private var originalTeachers: [String] {
        Array(Set(courseSlots.map(\.teacher).filter { !$0.isEmpty })).sorted()
    }

    private var roomKeys: [String] {
        var keys = originalRooms
        let extra = (custom.roomAliases ?? [:]).keys
            .filter { !$0.isEmpty && !keys.contains($0) }
            .sorted()
        keys.append(contentsOf: extra)
        if keys.isEmpty { keys = [""] }
        return keys
    }

    private var showsRoomLabels: Bool {
        roomKeys.filter { !$0.isEmpty }.count > 1
    }

    private var contentHeight: CGFloat {
        30 + topBarHeight + 14 + pagesHeight + 16
    }

    private var detentHeight: CGFloat {
        let screenHeight = UIScreen.main.bounds.height
        return min(max(340, contentHeight + 34), max(340, screenHeight - 96))
    }

    private var compactDetent: PresentationDetent {
        .height(detentHeight)
    }

    private var needsPagesScroll: Bool {
        let screenHeight = UIScreen.main.bounds.height
        let visibleSheetHeight = min(detentHeight, screenHeight - keyboardHeight - 56)
        let availablePagesHeight = visibleSheetHeight - (30 + topBarHeight + 14 + 16)
        return pagesHeight > availablePagesHeight + 0.5
    }

    private var pagesStack: some View {
        ZStack(alignment: .top) {
            notesPage
                .opacity(selectedPage == .notes ? 1 : 0)
                .allowsHitTesting(selectedPage == .notes)
                .accessibilityHidden(selectedPage != .notes)

            colorPage
                .opacity(selectedPage == .color ? 1 : 0)
                .allowsHitTesting(selectedPage == .color)
                .accessibilityHidden(selectedPage != .color)
        }
        .background(
            GeometryReader { g in
                Color.clear.preference(key: CourseSheetPagesHeightKey.self, value: g.size.height)
            }
        )
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 14) {
                topBar
                    .background(
                        GeometryReader { g in
                            Color.clear.preference(key: CourseSheetTopBarHeightKey.self, value: g.size.height)
                        }
                    )

                if needsPagesScroll {
                    ScrollView(.vertical, showsIndicators: false) {
                        pagesStack
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    pagesStack
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 30)
            .padding(.bottom, 16)
            .frame(width: proxy.size.width, alignment: .topLeading)
        }
        .ignoresSafeArea(.keyboard, edges: needsPagesScroll ? [] : .bottom)
        .onPreferenceChange(CourseSheetTopBarHeightKey.self) { height in
            guard height > 0, !didMeasureTopBar else { return }
            didMeasureTopBar = true
            topBarHeight = height
        }
        .onPreferenceChange(CourseSheetPagesHeightKey.self) { height in
            guard height > 0, !didMeasurePages else { return }
            didMeasurePages = true
            pagesHeight = height
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                keyboardHeight = frame.height
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardHeight = 0
        }
        .presentationDetents([compactDetent], selection: .constant(compactDetent))
        .presentationDragIndicator(.visible)
        .onAppear {
            let saved = model.customization(for: courseName)
            displayName = saved.displayName ?? ""
            roomDrafts = initialRoomDrafts(from: saved)
            selectedPage = .notes
            pickerPage = .wheel
            syncPicker(with: effectiveColor)
        }
        .onDisappear {
            onCommitAliases(displayName, roomDrafts)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            CourseSheetSegmentedControl(
                titles: ["备注", "颜色"],
                selectedIndex: selectedPage == .notes ? 0 : 1,
                onSelect: { index in
                    focusedField = nil
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedPage = index == 0 ? .notes : .color
                    }
                }
            )
            .frame(maxWidth: .infinity)

            Button {
                focusedField = nil
                dismiss()
            } label: {
                Text("完成")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.vertical, 6)
                    .padding(.leading, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var notesPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerCard
            aliasSection
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var colorPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle()
                    .fill(effectiveColor)
                    .frame(width: 24, height: 24)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 1) {
                    Text(courseName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("格子颜色")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if custom.colorHex != nil {
                    Button("恢复默认配色") {
                        model.resetCourseColor(for: courseName)
                        syncPicker(with: defaultColor)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                }
            }

            Group {
                if pickerPage == .wheel {
                    VStack(spacing: 8) {
                        CircularCourseColorWheel(
                            hue: pickerHue,
                            saturation: pickerSaturation,
                            brightness: pickerBrightness
                        ) { newHue, newSaturation in
                            pickerHue = newHue
                            pickerSaturation = newSaturation
                            applyPickerColor()
                        }
                        .frame(width: 170, height: 170)

                        HStack(spacing: 10) {
                            Image(systemName: "sun.max.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                            Slider(value: Binding(
                                get: { pickerBrightness },
                                set: { newValue in
                                    pickerBrightness = newValue
                                    applyPickerColor()
                                }
                            ), in: 0.12...1)
                            .tint(effectiveColor)
                            Circle()
                                .fill(effectiveColor)
                                .frame(width: 26, height: 26)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                        }
                    }
                } else {
                    paletteGrid
                }
            }
            .frame(height: 224, alignment: .top)

            CourseSheetSegmentedControl(
                titles: ["圆盘调色器", "格子调色器"],
                selectedIndex: pickerPage == .grid ? 1 : 0,
                onSelect: { index in
                    withAnimation(.easeInOut(duration: 0.18)) {
                        pickerPage = index == 0 ? .wheel : .grid
                    }
                    if index == 0 {
                        syncPicker(with: effectiveColor)
                    }
                }
            )
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func roomBinding(for room: String) -> Binding<String> {
        Binding(
            get: { roomDrafts[room] ?? "" },
            set: { roomDrafts[room] = $0 }
        )
    }

    private func initialRoomDrafts(from custom: CourseCustomization) -> [String: String] {
        let aliases = custom.normalizedRoomAliases
        let legacy = (custom.roomName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var drafts: [String: String] = [:]
        for room in roomKeys {
            if let alias = aliases[room] {
                drafts[room] = alias
            } else if aliases.isEmpty, !legacy.isEmpty {
                drafts[room] = legacy
            } else {
                drafts[room] = ""
            }
        }
        return drafts
    }

    private func roomPlaceholder(for room: String) -> String {
        if showsRoomLabels && !room.isEmpty {
            return "备注名（显示在格子与小组件）"
        }
        return "教室备注（显示在格子与小组件）"
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Circle()
                    .fill(effectiveColor)
                    .frame(width: 32, height: 32)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 2) {
                    Text(courseName)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                if custom.colorHex != nil {
                    Text("已自定义")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
            }
            if !originalRooms.isEmpty || !originalTeachers.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    if !originalRooms.isEmpty {
                        metadataRow(icon: "mappin.and.ellipse", text: "原教室：\(originalRooms.joined(separator: "、"))")
                    }
                    if !originalTeachers.isEmpty {
                        metadataRow(icon: "person", text: "教师：\(originalTeachers.joined(separator: "、"))")
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func metadataRow(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 16)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var aliasSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("备注名")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.leading, 4)

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "character.cursor.ibeam")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                    TextField("课名备注（显示在格子与小组件）", text: $displayName)
                        .focused($focusedField, equals: "name")
                }
                .padding(.horizontal, 12)
                .frame(height: 46)

                ForEach(Array(roomKeys.enumerated()), id: \.element) { _, room in
                    Divider()
                        .padding(.leading, 42)

                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            if showsRoomLabels && !room.isEmpty {
                                Text(room)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            TextField(roomPlaceholder(for: room), text: roomBinding(for: room))
                                .focused($focusedField, equals: "room:\(room)")
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: showsRoomLabels && !room.isEmpty ? 54 : 46)
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var paletteGrid: some View {
        LazyVGrid(columns: paletteColumns, spacing: 6) {
            ForEach(0..<49, id: \.self) { index in
                let row = index / 7
                let col = index % 7
                let color = Self.paletteColor(col: col, row: row)
                let hex = WidgetStyleStore.hex(from: color)
                let selected = hex?.lowercased() == custom.colorHex?.lowercased()
                Button {
                    if let hex {
                        model.setCourseColorHex(hex, for: courseName)
                    }
                } label: {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(color)
                        .frame(height: 26)
                        .overlay {
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(row <= 2 ? Color(red: 0.08, green: 0.08, blue: 0.1) : Color.white)
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected ? Color.primary.opacity(0.7) : Color.clear, lineWidth: 2)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private static func paletteColor(col: Int, row: Int) -> Color {
        Color(
            hue: paletteHues[col],
            saturation: 0.82,
            brightness: paletteShades[row]
        )
    }

    private func syncPicker(with color: Color) {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        UIColor(color).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        pickerHue = Double(h)
        pickerSaturation = Double(s)
        pickerBrightness = Double(max(b, 0.12))
    }

    private func applyPickerColor() {
        let color = Color(hue: pickerHue, saturation: pickerSaturation, brightness: pickerBrightness)
        if let hex = WidgetStyleStore.hex(from: color) {
            model.setCourseColorHex(hex, for: courseName)
        }
    }
}

private struct CircularCourseColorWheel: View {
    let hue: Double
    let saturation: Double
    let brightness: Double
    let onChange: (Double, Double) -> Void

    private let hueStops: [Color] = (0...12).map { index in
        Color(hue: Double(index) / 12.0, saturation: 1, brightness: 1)
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let radius = side / 2
            let markerRadius = saturation * radius
            let angle = hue * 2 * .pi
            let markerX = radius + cos(angle) * markerRadius
            let markerY = radius + sin(angle) * markerRadius

            ZStack {
                Circle()
                    .fill(AngularGradient(gradient: Gradient(colors: hueStops), center: .center))
                Circle()
                    .fill(
                        RadialGradient(
                            gradient: Gradient(colors: [.white, .white.opacity(0)]),
                            center: .center,
                            startRadius: 0,
                            endRadius: radius
                        )
                    )
                Circle()
                    .fill(Color.black.opacity(1 - brightness))
                Circle()
                    .fill(Color(hue: hue, saturation: saturation, brightness: brightness))
                    .frame(width: 26, height: 26)
                    .overlay(Circle().strokeBorder(Color.white, lineWidth: 3))
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.18), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .position(x: markerX, y: markerY)
                    .allowsHitTesting(false)
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let dx = value.location.x - radius
                        let dy = value.location.y - radius
                        let dist = sqrt(dx * dx + dy * dy)
                        let sat = min(1, max(0, dist / radius))
                        var angle = atan2(dy, dx)
                        if angle < 0 { angle += 2 * .pi }
                        onChange(angle / (2 * .pi), sat)
                    }
            )
        }
        .aspectRatio(1, contentMode: .fit)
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

private struct WidgetEditorTarget: Identifiable {
    let id = UUID()
    let kind: WtsWidgetKind

    init(kind: WtsWidgetKind) {
        self.kind = kind
    }
}

struct WidgetSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var searchNav: MineSearchNavigator
    @Environment(\.scenePhase) private var scenePhase

    @State private var addedKinds: Set<String> = []
    @State private var loadingStatus = true
    @State private var styleRevision = UUID()
    @State private var editingTarget: WidgetEditorTarget?

    var body: some View {
        ScrollViewReader { proxy in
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
                        let kindRow = WidgetRegistry.row(for: kind)
                        let isAdded = addedKinds.contains(kind.rawValue)
                        let style = WidgetStyleStore.style(for: kind)
                        Button {
                            editingTarget = WidgetEditorTarget(kind: kind)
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
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .mineSearchAnchor(kindRow.uiAnchor, nav: searchNav)
                    }
                } header: {
                    Text(loadingStatus ? "桌面小组件" : "桌面小组件（已添加 \(addedKinds.count)/\(WtsWidgetKind.allCases.count)）")
                } footer: {
                    Text("点击任意小组件可更换自定义背景图或调整文字颜色。")
                }
                .id(styleRevision)

                Section {
                    NavigationLink {
                        ExpressPickupShortcutPage()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.12))
                                    .frame(width: 38, height: 38)
                                Image(systemName: WidgetRegistry.express.symbol ?? "shippingbox.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(WidgetRegistry.express.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("按图文教程添加到桌面")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .mineSearchAnchor(WidgetRegistry.express.uiAnchor, nav: searchNav)
                } header: {
                    Text("快捷指令")
                }

                Section("课表小组件显示") {
                    Picker(WidgetRegistry.mode.title, selection: Binding(
                        get: { model.widgetMode },
                        set: { model.update(widgetMode: $0) }
                    )) {
                        ForEach(Array(AppModel.widgetModeLabels.enumerated()), id: \.offset) { index, label in
                            Text(label).tag(index)
                        }
                    }
                    .mineSearchAnchor(WidgetRegistry.mode.uiAnchor, nav: searchNav)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("小组件")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: searchNav.revision) {
                guard let anchor = searchNav.targetAnchor, anchor.hasPrefix("widget_") else { return }
                try? await Task.sleep(for: .milliseconds(200))
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(anchor, anchor: .center)
                }
                searchNav.triggerHighlight(for: anchor)
            }
        }
        .task {
            await refreshStatus()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refreshStatus() }
            }
        }
        .sheet(item: $editingTarget) { target in
            WidgetStyleEditorView(kind: target.kind) {
                styleRevision = UUID()
            }
            .id(target.id)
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
        .onAppear {
            sheetDetent = Self.compactDetent
            pendingCropImage = nil
            selectedPhoto = nil
        }
        .onDisappear {
            sheetDetent = Self.compactDetent
            pendingCropImage = nil
            selectedPhoto = nil
        }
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
        }
    }

    private var sampleHeadline: String {
        switch kind {
        case .kcbSmall, .kcbMedium: return "计算机科学"
        case .electricity: return "56.44 度"
        case .showerCompact, .showerMulti: return "¥ 1.80"
        }
    }

    private var sampleSubtitle: String {
        switch kind {
        case .kcbSmall: return "1-2 节 · 东 101"
        case .kcbMedium: return "第 1/20 周"
        case .electricity: return "宿舍 1-101"
        case .showerCompact, .showerMulti: return "101 房 · 空闲"
        }
    }
}

// MARK: - 快递取件快捷指令子页面（单页内分页互动教程）

private struct ExpressPickupShortcutPage: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @AppStorage("wts_express_shortcut_visited_v1") private var hasVisitedShortcut = false

    private static let shortcutURL = URL(string: "workflow://shortcuts/00b36264a1b44304a2c0a9d605bf7121")!

    private struct Step: Identifiable {
        let id: Int
        let title: String
        let image: String?
    }

    private let steps: [Step] = [
        Step(id: 1, title: "前往添加快捷指令", image: nil),
        Step(id: 2, title: "点击底部的「添加快捷指令」", image: "ShortcutGuideStep1"),
        Step(id: 3, title: "回到桌面并长按桌面，点击左上角的「添加小组件」", image: "ShortcutGuideStep2"),
        Step(id: 4, title: "搜索「快捷指令」并点击它", image: "ShortcutGuideStep3"),
        Step(id: 5, title: "选择「快递取件-上了个学App」", image: "ShortcutGuideStep4")
    ]

    @State private var currentStep = 1

    var body: some View {
        VStack(spacing: 0) {
            progressIndicator
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(steps) { step in
                        pageView(step.id)
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
                .offset(x: -CGFloat(currentStep - 1) * geo.size.width)
                .animation(.spring(response: 0.38, dampingFraction: 0.88), value: currentStep)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            actionBar
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 10)
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.88), value: currentStep)
        .navigationTitle("快递取件快捷指令")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var progressIndicator: some View {
        HStack(spacing: 6) {
            ForEach(1...steps.count, id: \.self) { index in
                Capsule()
                    .fill(index <= currentStep ? Color.accentColor : Color.secondary.opacity(0.18))
                    .frame(width: index == currentStep ? 20 : 6, height: 6)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
        .animation(.easeInOut(duration: 0.25), value: currentStep)
    }

    @ViewBuilder
    private func pageView(_ step: Int) -> some View {
        if step == 1 {
            GeometryReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        shortcutPreviewCard
                        VStack(spacing: 6) {
                            Text("第 1 步 · 共 \(steps.count) 步")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                            Text("前往添加快捷指令")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.primary)
                            Text("点击下方按钮，在快捷指令 App 中获取「快递取件-上了个学App」。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 8)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height, alignment: .center)
                }
            }
        } else {
            GeometryReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        VStack(spacing: 4) {
                            Text("第 \(step) 步 · 共 \(steps.count) 步")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                            Text(steps[step - 1].title)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                        }
                        if let image = steps[step - 1].image {
                            Image(image)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 200)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(Color.secondary.opacity(0.16), lineWidth: 0.75)
                                )
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height, alignment: .center)
                }
            }
        }
    }

    private var actionBar: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 10
            let available = max(geo.size.width - spacing, 0)
            let narrow = available * 0.2
            let wide = available * 0.8
            let showTrailing = currentStep > 1 || hasVisitedShortcut
            let leadingWidth = currentStep == 1
                ? (hasVisitedShortcut ? wide : available)
                : narrow
            let trailingWidth = currentStep == 1 ? narrow : wide

            ZStack {
                leadingActionButton
                    .frame(width: leadingWidth, height: 46)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if showTrailing {
                    trailingActionButton
                        .frame(width: trailingWidth, height: 46)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.38, dampingFraction: 0.88), value: currentStep)
            .animation(.spring(response: 0.38, dampingFraction: 0.88), value: hasVisitedShortcut)
        }
        .frame(height: 46)
    }

    private var leadingActionButton: some View {
        let isFirstStep = currentStep == 1
        return Button {
            if isFirstStep {
                hasVisitedShortcut = true
                openURL(Self.shortcutURL)
                advance(to: 2)
            } else {
                advance(to: currentStep - 1)
            }
        } label: {
            HStack(spacing: 6) {
                if isFirstStep {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 15, weight: .semibold))
                }
                Text(isFirstStep ? "前往添加快捷指令" : "上一页")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(isFirstStep ? Color.white : Color.accentColor)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(
                isFirstStep ? Color.accentColor : Color.accentColor.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var trailingActionButton: some View {
        let isLastStep = currentStep == steps.count
        return Button {
            if isLastStep {
                dismiss()
            } else {
                advance(to: currentStep + 1)
            }
        } label: {
            Text(isLastStep ? "完成" : "下一页")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isLastStep ? Color.white : Color.accentColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.opacity)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(
                    isLastStep ? Color.accentColor : Color.accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    private var shortcutPreviewCard: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 92, height: 92)
                    .shadow(color: Color.accentColor.opacity(0.28), radius: 10, y: 5)
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 5) {
                Text("快递取件-上了个学App")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.primary)
                Text("快捷指令")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 10) {
                featureChip(icon: "qrcode", title: "身份码")
                featureChip(icon: "shippingbox", title: "快递列表")
            }
        }
        .padding(.vertical, 22)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 0.75)
        )
    }

    private func featureChip(icon: String, title: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
            Text(title)
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
    }

    private func advance(to step: Int) {
        guard step != currentStep else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) {
            currentStep = step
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

// MARK: - 「我的」页全局设置搜索引擎与历史记录

private extension View {
    /// 纯色胶囊 + 细描边与轻阴影：避免逐帧改变宽度时触发实时高斯模糊重绘，保证 120Hz 展开零掉帧
    func mineSearchPillGlass() -> some View {
        self
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.06), radius: 6, x: 0, y: 2)
    }
}

private struct MineSearchEntry: Identifiable {
    let id: String
    let title: String
    let breadcrumb: String
    let keywords: [String]
    /// 复用原设置页的图标；原选项无图标时传 nil，搜索结果不显示图标
    let symbol: String?
    let route: [MineDestination]
    let anchor: String?
    var expandNotifyDetail: Bool = false
}

private struct MineSearchMatch: Identifiable {
    let entry: MineSearchEntry
    let score: Int
    var id: String { entry.id }
}

private enum MineSearchHistory {
    private static let key = "wts_mine_search_history_v1"
    private static let maxCount = 10

    static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    @discardableResult
    static func record(_ raw: String) -> [String] {
        let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return load() }
        var list = load().filter { $0 != term }
        list.insert(term, at: 0)
        if list.count > maxCount {
            list = Array(list.prefix(maxCount))
        }
        UserDefaults.standard.set(list, forKey: key)
        return list
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

private enum MineSearchIndex {
    static let entries: [MineSearchEntry] = MineSearchRegistry.searchEntries

    static func search(_ rawQuery: String) -> [MineSearchMatch] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        return entries.compactMap { entry -> MineSearchMatch? in
            let titleLower = entry.title.lowercased()
            let pathLower = entry.breadcrumb.lowercased()
            let kwLower = entry.keywords.map { $0.lowercased() }

            if titleLower == q { return MineSearchMatch(entry: entry, score: 100) }
            if titleLower.hasPrefix(q) { return MineSearchMatch(entry: entry, score: 90) }
            if titleLower.contains(q) { return MineSearchMatch(entry: entry, score: 80) }
            if kwLower.contains(where: { $0.contains(q) }) { return MineSearchMatch(entry: entry, score: 70) }
            if pathLower.contains(q) { return MineSearchMatch(entry: entry, score: 60) }
            if isSubsequence(q, in: titleLower) { return MineSearchMatch(entry: entry, score: 50) }
            if kwLower.contains(where: { isSubsequence(q, in: $0) }) { return MineSearchMatch(entry: entry, score: 40) }
            if isSubsequence(q, in: pathLower) { return MineSearchMatch(entry: entry, score: 30) }
            return nil
        }
        .sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.entry.title.count < rhs.entry.title.count
        }
    }

    private static func isSubsequence(_ query: String, in text: String) -> Bool {
        var idx = text.startIndex
        for ch in query {
            guard let found = text[idx...].firstIndex(of: ch) else { return false }
            idx = text.index(after: found)
        }
        return true
    }

    /// 对精确命中的字符（优先连续子串，其次子序列命中字符）着色为蓝色
    static func highlightedText(_ text: String, query: String, baseColor: Color = .primary) -> AttributedString {
        var result = AttributedString(text)
        result.foregroundColor = baseColor

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return result }

        let lowerText = text.lowercased()
        let lowerQ = q.lowercased()

        // 1. 连续子串精确匹配：所有命中片段变蓝
        var matchedAny = false
        var searchStart = lowerText.startIndex
        while let range = lowerText.range(of: lowerQ, range: searchStart..<lowerText.endIndex) {
            if let attrStart = AttributedString.Index(range.lowerBound, within: result),
               let attrEnd = AttributedString.Index(range.upperBound, within: result) {
                result[attrStart..<attrEnd].foregroundColor = .accentColor
                matchedAny = true
            }
            searchStart = range.upperBound
        }
        if matchedAny { return result }

        // 2. 模糊子序列匹配：逐字标蓝
        var cursor = lowerText.startIndex
        var hitRanges: [Range<String.Index>] = []
        for ch in lowerQ {
            guard let found = lowerText[cursor...].firstIndex(of: ch) else {
                hitRanges.removeAll()
                break
            }
            let next = lowerText.index(after: found)
            hitRanges.append(found..<next)
            cursor = next
        }
        for r in hitRanges {
            if let attrStart = AttributedString.Index(r.lowerBound, within: result),
               let attrEnd = AttributedString.Index(r.upperBound, within: result) {
                result[attrStart..<attrEnd].foregroundColor = .accentColor
            }
        }
        return result
    }
}

// MARK: - 学生等级卡数据推算（Lv1 ~ Lv3 + 本学期进度）

struct StudentLevelInfo {
    let level: Int          // 1 = 白银, 2 = 浅金, 3 = 深金
    let levelLabel: String  // "Lv1" / "Lv2" / "Lv3"
    let gradeShort: String  // "25级"
    let enrollText: String  // "2025-09-12 入学"
    let isFemale: Bool
    let progress: Double    // 0.0 ... 1.0
    let progressPercent: Int
    let currentWeek: Int
    let totalWeeks: Int
    let remainText: String

    static func make(from timetable: Timetable, now: Date = Date()) -> StudentLevelInfo {
        let cal = Calendar.current
        let curYear = cal.component(.year, from: now)
        let curMonth = cal.component(.month, from: now)

        var enrollYear: Int? = nil
        var enrollDisplay = ""
        if let raw = timetable.enrollmentDate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let parts = raw.split(separator: "-")
            if let y = parts.first.flatMap({ Int($0) }), (2015...2040).contains(y) {
                enrollYear = y
                enrollDisplay = "\(raw) 入学"
            }
        }
        if enrollYear == nil {
            let prefix4 = String(timetable.studentNo.prefix(4))
            if let y = Int(prefix4), (2015...2040).contains(y) {
                enrollYear = y
                enrollDisplay = "\(y) 年入学"
            }
        }
        let resolvedEnrollYear = enrollYear ?? (curMonth >= 9 ? curYear : curYear - 1)
        if enrollDisplay.isEmpty {
            enrollDisplay = "\(resolvedEnrollYear) 年入学"
        }

        let academicYear = curMonth >= 9 ? curYear : (curYear - 1)
        let rawLevel = academicYear - resolvedEnrollYear + 1
        let level = min(3, max(1, rawLevel))
        let gradeShort = String(format: "%02d级", resolvedEnrollYear % 100)
        let isFemale = (timetable.gender ?? "").contains("女")

        let totalWeeks = max(1, timetable.totalWeeks)
        let start = cal.startOfDay(for: timetable.firstMonday)
        let endDay = cal.date(byAdding: .day, value: totalWeeks * 7, to: start) ?? start
        let totalSpan = max(1.0, endDay.timeIntervalSince(start))
        let elapsed = now.timeIntervalSince(start)
        let progress = min(1.0, max(0.0, elapsed / totalSpan))
        let pct = Int((progress * 100.0).rounded())

        let rawWeek = timetable.weekOf(now)
        let clampedWeek = min(totalWeeks, max(1, rawWeek))
        let remainWeeks = max(0, totalWeeks - clampedWeek)
        let remainText: String
        if rawWeek <= 0 {
            remainText = "新学期即将开启 · 共 \(totalWeeks) 周"
        } else if progress >= 1.0 {
            remainText = "本学期已过 100% · 圆满收官"
        } else if remainWeeks == 0 {
            remainText = "本学期已过 \(pct)% · 最后一周冲刺"
        } else {
            remainText = "本学期已过 \(pct)% · 距期末 \(remainWeeks) 周"
        }

        return StudentLevelInfo(
            level: level,
            levelLabel: "Lv\(level)",
            gradeShort: gradeShort,
            enrollText: enrollDisplay,
            isFemale: isFemale,
            progress: progress,
            progressPercent: pct,
            currentWeek: clampedWeek,
            totalWeeks: totalWeeks,
            remainText: remainText
        )
    }

    /// 未登录教务时用于设置页实时预览的占位数据
    static func previewFallback() -> StudentLevelInfo {
        StudentLevelInfo(
            level: 2,
            levelLabel: "Lv2",
            gradeShort: "25级",
            enrollText: "",
            isFemale: false,
            progress: 0.62,
            progressPercent: 62,
            currentWeek: 12,
            totalWeeks: 19,
            remainText: "本学期已过 62% · 距期末 7 周"
        )
    }
}

/// 学生等级卡右侧人物自定义图片存储（原样保存 PNG/JPG/GIF/WebP/HEIC 字节以保留透明通道与动图帧）
@MainActor
final class StudentCardAvatarStore: ObservableObject {
    static let shared = StudentCardAvatarStore()

    @Published private(set) var customData: Data?
    @Published private(set) var revision = UUID()

    var hasCustomAvatar: Bool { customData != nil }

    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.fileURL = base.appendingPathComponent("student_card_custom_avatar.bin")
        self.customData = try? Data(contentsOf: fileURL)
    }

    @discardableResult
    func save(_ data: Data) -> Bool {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(src) > 0 else {
            return false
        }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: fileURL, options: .atomic)
            customData = data
            revision = UUID()
            return true
        } catch {
            return false
        }
    }

    func reset() {
        try? FileManager.default.removeItem(at: fileURL)
        customData = nil
        revision = UUID()
    }
}

/// 支持静态透明 PNG/WebP/HEIC/JPG 以及动态 GIF/WebP 的透明底渲染视图
private struct AnimatedAvatarImageView: UIViewRepresentable {
    let data: Data
    let revision: UUID

    final class Coordinator {
        var lastRevision: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIImageView {
        let iv = UIImageView()
        iv.backgroundColor = .clear
        iv.isOpaque = false
        iv.contentMode = .scaleAspectFit
        iv.clipsToBounds = false
        iv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        iv.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        iv.setContentHuggingPriority(.defaultLow, for: .horizontal)
        iv.setContentHuggingPriority(.defaultLow, for: .vertical)
        return iv
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
        guard context.coordinator.lastRevision != revision else { return }
        context.coordinator.lastRevision = revision
        uiView.image = Self.decodeImage(from: data)
    }

    private static func decodeImage(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let count = CGImageSourceGetCount(source)
        if count <= 1 {
            return UIImage(data: data)
        }
        var frames: [UIImage] = []
        frames.reserveCapacity(count)
        var totalDuration: Double = 0
        let maxPixel = 512
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        for i in 0..<count {
            let cgImg = CGImageSourceCreateThumbnailAtIndex(source, i, thumbOpts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, i, nil)
            guard let cgImg else { continue }
            frames.append(UIImage(cgImage: cgImg))
            totalDuration += frameDuration(source: source, index: i)
        }
        guard !frames.isEmpty else { return UIImage(data: data) }
        return UIImage.animatedImage(with: frames, duration: max(totalDuration, 0.1))
    }

    private static func frameDuration(source: CGImageSource, index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }
        if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let d = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, d > 0.01 { return max(d, 0.02) }
            if let d = gif[kCGImagePropertyGIFDelayTime] as? Double, d > 0.01 { return max(d, 0.02) }
        }
        if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            if let d = webp[kCGImagePropertyWebPUnclampedDelayTime] as? Double, d > 0.01 { return max(d, 0.02) }
            if let d = webp[kCGImagePropertyWebPDelayTime] as? Double, d > 0.01 { return max(d, 0.02) }
        }
        return 0.1
    }
}

/// 卡片右侧人物视图（自定义图片/动图优先，否则使用内置性别匹配 3D 形象）
private struct StudentCardAvatarView: View {
    let customData: Data?
    let revision: UUID
    let fallbackAsset: String

    var body: some View {
        if let data = customData {
            AnimatedAvatarImageView(data: data, revision: revision)
                .frame(width: 138, height: 138)
        } else {
            Image(fallbackAsset)
                .resizable()
                .scaledToFit()
                .frame(height: 138)
        }
    }
}

private struct PendingAvatarImport: Identifiable {
    let id = UUID()
    let data: Data
}

/// 三级页：学生等级卡设置（开关 + 自定义人物/GIF 热更换 + 裁选/MobileSAM 抠图 + 3D 实时预览）
private struct StudentLevelCardSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var searchNav: MineSearchNavigator
    @AppStorage("showStudentLevelCard") private var showLevelCard = true
    @ObservedObject private var avatarStore = StudentCardAvatarStore.shared

    @State private var pickedPhoto: PhotosPickerItem?
    @State private var pendingImport: PendingAvatarImport?
    @State private var showResetAvatarAlert = false
    @State private var errorHint: String?

    private var previewInfo: StudentLevelInfo {
        if let tt = model.timetable {
            return StudentLevelInfo.make(from: tt)
        }
        return StudentLevelInfo.previewFallback()
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section("显示设置") {
                    Toggle(LevelCardRegistry.toggle.title, isOn: $showLevelCard)
                        .mineSearchAnchor(LevelCardRegistry.toggle.uiAnchor, nav: searchNav)
                }

                Section {
                    PhotosPicker(selection: $pickedPhoto, matching: .images) {
                        Label(
                            avatarStore.hasCustomAvatar ? LevelCardRegistry.avatar.title : "选择人物图片",
                            systemImage: LevelCardRegistry.avatar.symbol ?? "photo.on.rectangle.angled"
                        )
                    }
                    .mineSearchAnchor(LevelCardRegistry.avatar.uiAnchor, nav: searchNav)

                    if avatarStore.hasCustomAvatar {
                        Button(role: .destructive) {
                            showResetAvatarAlert = true
                        } label: {
                            Label("恢复默认", systemImage: "arrow.counterclockwise")
                        }
                    }

                    if let errorHint {
                        Text(errorHint)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("自定义人物形象")
                } footer: {
                    Text("选图后将先进入裁选；若图片本身不含透明通道（或非 PNG/GIF/WebP），将自动转换并通过 MobileSAM 交互抠图去除底色。")
                }

                Section {
                    EmptyView()
                } header: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("实时效果预览")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                        StudentLevelCardView(info: previewInfo)
                    }
                    .textCase(nil)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("学生等级卡")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: searchNav.revision) {
                guard let anchor = searchNav.targetAnchor, anchor.hasPrefix("card_") else { return }
                try? await Task.sleep(nanoseconds: 140_000_000)
                withAnimation(.easeInOut(duration: 0.28)) {
                    proxy.scrollTo(anchor, anchor: .center)
                }
                searchNav.triggerHighlight(for: anchor)
            }
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                Task {
                    defer { pickedPhoto = nil }
                    if let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty {
                        errorHint = nil
                        pendingImport = PendingAvatarImport(data: data)
                    } else {
                        errorHint = "无法读取该图片，请尝试其他图片文件。"
                    }
                }
            }
            .fullScreenCover(item: $pendingImport) { item in
                AvatarImportFlowSheet(
                    rawData: item.data,
                    onCancel: { pendingImport = nil },
                    onComplete: { finalData in
                        if avatarStore.save(finalData) {
                            errorHint = nil
                        } else {
                            errorHint = "图片保存失败，请重试。"
                        }
                        pendingImport = nil
                    }
                )
            }
            .alert("恢复默认人物形象", isPresented: $showResetAvatarAlert) {
                Button("取消", role: .cancel) {}
                Button("恢复默认", role: .destructive) {
                    avatarStore.reset()
                    errorHint = nil
                }
            } message: {
                Text("将清除当前自定义人物图片，恢复为系统默认 3D 学生形象。")
            }
        }
    }
}

@MainActor
final class StudentCardTiltMonitor: ObservableObject {
    @Published var pitch: Double = 0
    @Published var roll: Double = 0

    private let manager = CMMotionManager()
    private var basePitch: Double?
    private var baseRoll: Double?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        basePitch = nil
        baseRoll = nil
        manager.deviceMotionUpdateInterval = 1.0 / 60.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let p = motion.attitude.pitch
            let r = motion.attitude.roll
            if self.basePitch == nil {
                self.basePitch = p
                self.baseRoll = r
            }
            self.basePitch = (self.basePitch ?? p) * 0.992 + p * 0.008
            self.baseRoll = (self.baseRoll ?? r) * 0.992 + r * 0.008

            let dp = max(-1.0, min(1.0, (p - (self.basePitch ?? p)) / 0.45))
            let dr = max(-1.0, min(1.0, (r - (self.baseRoll ?? r)) / 0.45))

            let alpha = 0.16
            self.pitch += (dp - self.pitch) * alpha
            self.roll += (dr - self.roll) * alpha
        }
    }

    func stop() {
        if manager.isDeviceMotionActive {
            manager.stopDeviceMotionUpdates()
        }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
            pitch = 0
            roll = 0
        }
    }
}


// MARK: - 3D 立体金属学生等级卡（V3 展台透视 + 陀螺仪重力感应 + 动态扫光）

struct StudentLevelCardView: View {
    let info: StudentLevelInfo
    @ObservedObject private var avatarStore = StudentCardAvatarStore.shared
    @StateObject private var tilt = StudentCardTiltMonitor()
    @State private var dragPitch: Double = 0
    @State private var dragRoll: Double = 0

    private var activePitch: Double { max(-1, min(1, tilt.pitch + dragPitch)) }
    private var activeRoll: Double { max(-1, min(1, tilt.roll + dragRoll)) }

    private struct Palette {
        let cardGradient: [Color]
        let slabEdge: Color
        let rimLight: [Color]
        let sheenColor: Color
        let sheenOpacity: Double
        let lvGradient: [Color]
        let lvExtrude: Color
        let titleColor: Color
        let subColor: Color
        let pillBg: Color
        let pillBorder: Color
        let trackBg: Color
        let trackFill: [Color]
        let thumbColor: Color
        let shadowColor: Color
        let shadowOpacity: Double
    }

    private var palette: Palette {
        switch info.level {
        case 1: // Lv1 白银
            return Palette(
                cardGradient: [
                    Color(red: 0.97, green: 0.99, blue: 1.00),
                    Color(red: 0.87, green: 0.91, blue: 0.95),
                    Color(red: 0.76, green: 0.82, blue: 0.89),
                    Color(red: 0.61, green: 0.69, blue: 0.79)
                ],
                slabEdge: Color(red: 0.49, green: 0.58, blue: 0.69),
                rimLight: [.white.opacity(0.95), Color(red: 0.91, green: 0.94, blue: 0.98).opacity(0.5), Color(red: 0.54, green: 0.63, blue: 0.74).opacity(0.3)],
                sheenColor: .white,
                sheenOpacity: 0.62,
                lvGradient: [Color(red: 0.37, green: 0.47, blue: 0.59), Color(red: 0.17, green: 0.26, blue: 0.37), Color(red: 0.09, green: 0.16, blue: 0.23)],
                lvExtrude: Color(red: 0.56, green: 0.65, blue: 0.75),
                titleColor: Color(red: 0.11, green: 0.17, blue: 0.24),
                subColor: Color(red: 0.24, green: 0.32, blue: 0.42),
                pillBg: Color(red: 0.11, green: 0.17, blue: 0.24).opacity(0.11),
                pillBorder: Color(red: 0.11, green: 0.17, blue: 0.24).opacity(0.15),
                trackBg: Color(red: 0.11, green: 0.17, blue: 0.24).opacity(0.16),
                trackFill: [Color(red: 0.31, green: 0.46, blue: 0.65), Color(red: 0.13, green: 0.23, blue: 0.37)],
                thumbColor: .white,
                shadowColor: Color(red: 0.08, green: 0.13, blue: 0.20),
                shadowOpacity: 0.24
            )
        case 2: // Lv2 浅金
            return Palette(
                cardGradient: [
                    Color(red: 1.00, green: 0.98, blue: 0.89),
                    Color(red: 0.96, green: 0.86, blue: 0.58),
                    Color(red: 0.87, green: 0.70, blue: 0.34),
                    Color(red: 0.75, green: 0.56, blue: 0.18)
                ],
                slabEdge: Color(red: 0.60, green: 0.43, blue: 0.09),
                rimLight: [Color(red: 1.00, green: 0.99, blue: 0.95).opacity(0.95), Color(red: 1.00, green: 0.92, blue: 0.66).opacity(0.55), Color(red: 0.62, green: 0.43, blue: 0.09).opacity(0.35)],
                sheenColor: Color(red: 1.00, green: 0.99, blue: 0.94),
                sheenOpacity: 0.65,
                lvGradient: [Color(red: 0.79, green: 0.54, blue: 0.14), Color(red: 0.58, green: 0.36, blue: 0.04), Color(red: 0.36, green: 0.21, blue: 0.01)],
                lvExtrude: Color(red: 0.91, green: 0.73, blue: 0.36),
                titleColor: Color(red: 0.24, green: 0.15, blue: 0.02),
                subColor: Color(red: 0.41, green: 0.27, blue: 0.05),
                pillBg: Color(red: 0.24, green: 0.15, blue: 0.02).opacity(0.12),
                pillBorder: Color(red: 0.24, green: 0.15, blue: 0.02).opacity(0.16),
                trackBg: Color(red: 0.24, green: 0.15, blue: 0.02).opacity(0.17),
                trackFill: [Color(red: 0.68, green: 0.45, blue: 0.07), Color(red: 0.39, green: 0.23, blue: 0.01)],
                thumbColor: Color(red: 1.00, green: 0.99, blue: 0.94),
                shadowColor: Color(red: 0.40, green: 0.25, blue: 0.02),
                shadowOpacity: 0.26
            )
        default: // Lv3 深金
            return Palette(
                cardGradient: [
                    Color(red: 0.43, green: 0.32, blue: 0.13),
                    Color(red: 0.27, green: 0.19, blue: 0.08),
                    Color(red: 0.15, green: 0.11, blue: 0.04),
                    Color(red: 0.08, green: 0.05, blue: 0.02)
                ],
                slabEdge: Color(red: 0.65, green: 0.49, blue: 0.18),
                rimLight: [Color(red: 1.00, green: 0.91, blue: 0.68).opacity(0.88), Color(red: 0.81, green: 0.63, blue: 0.26).opacity(0.48), Color(red: 0.33, green: 0.23, blue: 0.07).opacity(0.30)],
                sheenColor: Color(red: 1.00, green: 0.92, blue: 0.68),
                sheenOpacity: 0.36,
                lvGradient: [Color(red: 1.00, green: 0.94, blue: 0.75), Color(red: 0.90, green: 0.72, blue: 0.36), Color(red: 0.66, green: 0.47, blue: 0.13)],
                lvExtrude: Color(red: 0.30, green: 0.20, blue: 0.05),
                titleColor: Color(red: 0.99, green: 0.90, blue: 0.66),
                subColor: Color(red: 0.82, green: 0.69, blue: 0.44),
                pillBg: Color(red: 0.97, green: 0.84, blue: 0.53).opacity(0.16),
                pillBorder: Color(red: 0.99, green: 0.90, blue: 0.66).opacity(0.28),
                trackBg: Color(red: 0.97, green: 0.84, blue: 0.53).opacity(0.20),
                trackFill: [Color(red: 1.00, green: 0.91, blue: 0.66), Color(red: 0.77, green: 0.54, blue: 0.17)],
                thumbColor: Color(red: 1.00, green: 0.96, blue: 0.80),
                shadowColor: .black,
                shadowOpacity: 0.44
            )
        }
    }

    var body: some View {
        let p = palette
        let deckRotX = 18.0 + activePitch * 10.0
        let deckRotY = activeRoll * 12.0

        ZStack(alignment: .topLeading) {
            // 1. 实体金属厚边 + 倾斜梯形金属卡面
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(p.slabEdge)
                    .offset(y: 4.5)
                    .shadow(color: p.shadowColor.opacity(p.shadowOpacity), radius: 18, x: CGFloat(-activeRoll * 10), y: 12)

                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: p.cardGradient,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        GeometryReader { geo in
                            RadialGradient(
                                colors: [p.sheenColor.opacity(info.level == 3 ? 0.22 : 0.42), .clear],
                                center: UnitPoint(x: 0.18 + activeRoll * 0.16, y: 0.10 + activePitch * 0.12),
                                startRadius: 8,
                                endRadius: geo.size.width * 0.65
                            )
                            LinearGradient(
                                colors: [.clear, p.sheenColor.opacity(p.sheenOpacity), p.sheenColor.opacity(p.sheenOpacity * 0.2), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 130, height: geo.size.height * 2.4)
                            .rotationEffect(.degrees(26))
                            .offset(
                                x: geo.size.width * 0.26 + CGFloat(activeRoll * 120),
                                y: -geo.size.height * 0.55 + CGFloat(activePitch * 24)
                            )
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) {
                                Spacer().frame(width: 96)
                                Text(info.gradeShort)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(p.titleColor)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 3.5)
                                    .background(p.pillBg, in: Capsule())
                                    .overlay(Capsule().strokeBorder(p.pillBorder, lineWidth: 0.8))
                                Spacer()
                            }
                            .padding(.top, 18)

                            Text("第 \(info.currentWeek) / \(info.totalWeeks) 周")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(p.subColor)
                                .padding(.top, 14)

                            Spacer(minLength: 10)

                            GeometryReader { g in
                                let trackW = max(80, g.size.width - 118)
                                let fillW = max(12, trackW * info.progress)
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(p.trackBg)
                                        .frame(width: trackW, height: 6.5)
                                    Capsule()
                                        .fill(LinearGradient(colors: p.trackFill, startPoint: .leading, endPoint: .trailing))
                                        .frame(width: fillW, height: 6.5)
                                    Circle()
                                        .fill(p.thumbColor)
                                        .frame(width: 12, height: 12)
                                        .shadow(color: p.thumbColor.opacity(0.9), radius: 5)
                                        .offset(x: fillW - 6)
                                }
                            }
                            .frame(height: 14)

                            Text(info.remainText)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(p.subColor.opacity(0.9))
                                .padding(.top, 6)
                                .padding(.bottom, 14)
                        }
                        .padding(.horizontal, 20)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Ellipse()
                            .fill(p.shadowColor.opacity(info.level == 3 ? 0.45 : 0.22))
                            .frame(width: 96, height: 20)
                            .blur(radius: 6)
                            .offset(x: -14 + CGFloat(activeRoll * 6), y: -22)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(
                                LinearGradient(colors: p.rimLight, startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: 1.4
                            )
                    )
            }
            .frame(height: 158)
            .padding(.top, 28)
            .rotation3DEffect(.degrees(deckRotX), axis: (x: 1, y: 0, z: 0), perspective: 0.48)
            .rotation3DEffect(.degrees(deckRotY), axis: (x: 0, y: 1, z: 0), perspective: 0.48)

            // 2. 扎根在左上角、顶部微微破框立起的 3D 金属 LvX
            ZStack {
                Text(info.levelLabel)
                    .font(.system(size: 42, weight: .black, design: .rounded))
                    .foregroundStyle(p.lvExtrude.opacity(0.88))
                    .offset(x: 1.5, y: 2.5)
                Text(info.levelLabel)
                    .font(.system(size: 42, weight: .black, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: p.lvGradient, startPoint: .top, endPoint: .bottom))
                    .shadow(color: p.shadowColor.opacity(info.level == 3 ? 0.5 : 0.22), radius: 8, x: 2, y: 6)
            }
            .padding(.leading, 20)
            .padding(.top, 18)
            .offset(x: CGFloat(activeRoll * 6), y: CGFloat(-activePitch * 4))
            .rotation3DEffect(.degrees(7 + activePitch * 5), axis: (x: 1, y: 0, z: 0), perspective: 0.55)
            .rotation3DEffect(.degrees(activeRoll * 7), axis: (x: 0, y: 1, z: 0), perspective: 0.55)

            // 3. 右侧独立抠图 3D 青春学生形象（支持热更换静态透明 PNG 与动态 GIF）
            HStack {
                Spacer()
                StudentCardAvatarView(
                    customData: avatarStore.customData,
                    revision: avatarStore.revision,
                    fallbackAsset: info.isFemale ? "StudentAvatarFemale" : "StudentAvatarMale"
                )
                .shadow(color: p.shadowColor.opacity(info.level == 3 ? 0.55 : 0.28), radius: 12, x: CGFloat(4 - activeRoll * 5), y: 10)
                .padding(.trailing, 10)
            }
            .padding(.top, 2)
            .offset(x: CGFloat(activeRoll * 10), y: CGFloat(-activePitch * 6))
            .rotation3DEffect(.degrees(4 + activePitch * 4), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(activeRoll * 6), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
        }
        .padding(.bottom, 16)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    dragRoll = max(-1, min(1, Double(value.translation.width / 110)))
                    dragPitch = max(-1, min(1, Double(-value.translation.height / 110)))
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) {
                        dragRoll = 0
                        dragPitch = 0
                    }
                }
        )
        .onAppear { tilt.start() }
        .onDisappear { tilt.stop() }
    }
}

