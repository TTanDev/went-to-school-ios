import SwiftUI

/// 统一的「我的」页：
/// - 教务系统账号与趣智校园账号
/// - 课表与成绩操作
/// - 「详细设置」二级页（收纳外观与个性化、通知与实时活动、桌面小组件）
/// - 运行日志与关于
struct MineView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var presentation: UserPresentation
    @EnvironmentObject private var store: AppDataStore

    @ObservedObject var flow: ShowerFlow

    // 教务弹窗状态
    @State private var showJwxtLogin = false
    @State private var showJwxtLogout = false
    @State private var showResult = false
    @State private var resultText = ""
    @State private var showDiff = false
    @State private var showFirstWeek = false
    @State private var pendingDiff: TimetableDiff?
    @State private var diffForSheet: TimetableDiff?

    // 趣智校园弹窗状态
    @State private var showQuzhiLogin = false
    @State private var showQuzhiLogout = false
    @State private var manageExpanded = false

    private var canLogoutQuzhi: Bool {
        flow.activeOrder == nil && flow.restoredOrders.isEmpty && !flow.controlBusy
    }

    var body: some View {
        NavigationStack {
            List {
                jwxtAccountSection
                quzhiAccountSection
                if model.hasCredential || model.timetable != nil {
                    academicSection
                }
                settingsAndMoreSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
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
                Text("会同时清除本机保存的教务账号密码、课表和成绩缓存")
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
            .alert(resultText, isPresented: $showResult) {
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
            }
            .sheet(isPresented: $showDiff) {
                if let diff = diffForSheet {
                    RefreshDiffSheet(diff: diff) { showDiff = false }
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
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

    // MARK: - 教务系统账号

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

    // MARK: - 趣智校园账号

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

                DisclosureGroup("账号管理", isExpanded: $manageExpanded) {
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

    // MARK: - 课表与成绩

    private var academicSection: some View {
        Section("课表与教务") {
            refreshTimetableButton
            refreshGradesButton
            refreshExamsButton
            if let timetable = model.timetable {
                LabeledContent("本学期", value: "\(timetable.term) · \(timetable.totalWeeks) 周")
                lastUpdatedRow
                firstWeekRow
                Toggle(isOn: Binding(
                    get: { model.silentRefreshEnabled },
                    set: { model.update(silentRefreshEnabled: $0) }
                )) {
                    Label("打开时静默刷新课表", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                }
            }
        }
    }

    private var refreshTimetableButton: some View {
        Button {
            Task {
                if model.hasCredential {
                    let hadUnread = model.unreadDiff.hasBaseline && !model.unreadDiff.isEmpty
                    let outcome = await model.refresh()
                    switch outcome {
                    case .skipped:
                        break
                    case .failed:
                        resultText = "刷新失败：\(model.errorMessage ?? "未知错误")"
                        showResult = true
                    case .success(let diff):
                        if let diff, diff.hasBaseline {
                            if diff.isEmpty {
                                resultText = "已更新到最新课表，当前无变化"
                            } else if hadUnread {
                                resultText = "已更新到最新课表，有变化（含此前未读）"
                            } else {
                                resultText = "已更新到最新课表，有变化"
                            }
                            pendingDiff = diff
                        } else {
                            resultText = "已更新到最新课表"
                            pendingDiff = nil
                        }
                        showResult = true
                    }
                } else {
                    showJwxtLogin = true
                }
            }
        } label: {
            HStack {
                Label("刷新课表", systemImage: "arrow.clockwise")
                Spacer()
                if model.busy {
                    ProgressView()
                } else if model.silentRefreshing {
                    Text("正在后台更新")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .disabled(model.isRefreshing)
    }

    private var refreshGradesButton: some View {
        Button {
            Task {
                if model.hasCredential {
                    let ok = await model.refreshGrades()
                    resultText = ok
                        ? "已更新学业成绩（共 \(model.grades?.allCourses.count ?? 0) 门课程）"
                        : "获取成绩失败：\(model.gradesError ?? "未知错误")"
                    pendingDiff = nil
                    showResult = true
                } else {
                    showJwxtLogin = true
                }
            }
        } label: {
            HStack {
                Label("刷新学业成绩", systemImage: "graduationcap")
                Spacer()
                if model.gradesBusy {
                    ProgressView()
                }
            }
        }
        .disabled(model.gradesBusy)
    }

    private var refreshExamsButton: some View {
        Button {
            Task {
                if model.hasCredential {
                    let ok = await model.refreshExams()
                    let count = model.exams?.latestTerm?.allEntriesSorted.count ?? 0
                    resultText = ok
                        ? "已更新考试安排（最新学期共 \(count) 门）"
                        : "获取考试安排失败：\(model.examsError ?? "未知错误")"
                    pendingDiff = nil
                    showResult = true
                } else {
                    showJwxtLogin = true
                }
            }
        } label: {
            HStack {
                Label("刷新考试安排", systemImage: "calendar.badge.clock")
                Spacer()
                if model.examsBusy {
                    ProgressView()
                }
            }
        }
        .disabled(model.examsBusy)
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

    @ViewBuilder
    private var firstWeekRow: some View {
        if let timetable = model.timetable {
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

    // MARK: - 设置与更多

    private var settingsAndMoreSection: some View {
        Section("更多") {
            NavigationLink {
                DetailedSettingsView()
            } label: {
                Label("详细设置", systemImage: "gearshape")
            }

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

            LabeledContent("版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"]
                as? String ?? "1.0.0")
        }
    }
}

// MARK: - 详细设置二级页

private struct DetailedSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var presentation: UserPresentation
    @Environment(\.appColors) private var colors
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @ObservedObject private var notifications = AppNotifications.shared

    @State private var notifyEnabled = Prefs.notifyEnabled
    @State private var trendEnabled = Prefs.trendEnabled
    @State private var liveActivityEnabled = Prefs.liveActivityEnabled
    @State private var notifyDetailExpanded = false
    @State private var backgroundExpanded = false

    var body: some View {
        List {
            appearanceSection
            notifySection
            widgetSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("详细设置")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await notifications.refreshAuthorization()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await notifications.refreshAuthorization() }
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

            DisclosureGroup("洗浴背景装扮", isExpanded: $backgroundExpanded) {
                Button {
                    presentation.page = .background
                } label: {
                    HStack {
                        Text("更换背景图片")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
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
