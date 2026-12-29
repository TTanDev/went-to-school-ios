import SwiftUI
import Combine

/// 根容器：统一主题、三 Tab 导航（课表 / 生活 / 我的）、全屏用水覆盖层、通知/小组件联动与挤号弹窗。
///
/// 与原淋浴 App 不同，打开直接进入课表首页，不强制拦截登录趣智校园；
/// 教务账号与趣智校园账号均可在「我的」页（或对应功能空状态）独立登录与退出。
struct MainRootView: View {
    @EnvironmentObject private var academic: AppModel
    @ObservedObject private var session = Session.shared
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab = 0
    @State private var lifePath = NavigationPath()
    @State private var minePath = NavigationPath()
    @State private var lifeScrollAnchor: String?
    @State private var lifeScrollRevision = UUID()
    @State private var showWidgetGuide = false
    @State private var launchSessionToken = UUID().uuidString
    @ObservedObject private var ecard = EcardStore.shared

    // 趣智校园业务容器（跨 Tab 存活）
    @StateObject private var flow = ShowerFlow()
    @StateObject private var store = AppDataStore()
    @StateObject private var userPresentation = UserPresentation()
    @StateObject private var scanner = BLEScanner()
    @StateObject private var deduct = DeductService()
    @StateObject private var kickWatch = KickWatch()
    @ObservedObject private var notifications = AppNotifications.shared
    @ObservedObject private var widgets = WidgetBridge.shared
    @ObservedObject private var updateMonitor = AppUpdateMonitor.shared
    @ObservedObject private var appToasts = AppToastCenter.shared
    @ObservedObject private var greetingCenter = GreetingPromptCenter.shared

    @State private var handlingNotification = false
    @State private var handlingWidget = false

    private var isDark: Bool {
        switch academic.appearance {
        case .system: return systemScheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    private var colors: AppColorSet {
        isDark ? .dark : .light
    }

    private var showerMinimized: Bool {
        get { !flow.usePageVisible }
        nonmutating set { flow.setUsePageVisible(!newValue, reason: "页面导航") }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let order = flow.activeOrder, !showerMinimized {
                colors.background.ignoresSafeArea()
                ShowerScreenView(
                    emoji: order.device.typeEmoji,
                    statusText: order.device.statusText,
                    location: order.device.displayName,
                    remaining: flow.remainingText(order),
                    estimatedFee: flow.estimatedFeeText(order),
                    elapsedSec: order.elapsedSeconds,
                    autoDisConSec: order.autoDisConRemain,
                    isStopping: flow.isStopping,
                    onStop: { Task { await flow.close() } },
                    onMinimize: minimizeShower
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 30).onEnded { value in
                        guard value.startLocation.x < 24, value.translation.width > 80,
                              abs(value.translation.height) < 50 else { return }
                        minimizeShower()
                    }
                )
                .transition(.identity)
            } else {
                TabView(selection: $tab) {
                    TimetableView()
                        .tabItem { Label("课表", systemImage: "calendar") }
                        .tag(0)

                    LifeView(
                        scanner: scanner,
                        store: store,
                        flow: flow,
                        deduct: deduct,
                        path: $lifePath,
                        scrollAnchor: $lifeScrollAnchor,
                        scrollRevision: lifeScrollRevision,
                        onResumeOrder: { showerMinimized = false }
                    )
                    .tabItem { Label("生活", systemImage: "sparkles") }
                    .tag(1)

                    MineView(flow: flow, path: $minePath)
                        .tabItem { Label("我的", systemImage: "person.crop.circle") }
                        .badge(updateMonitor.hasUpdate ? "新" : nil)
                        .tag(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .environmentObject(session)
        .environmentObject(store)
        .environmentObject(userPresentation)
        .environment(\.appColors, colors)
        .environment(\.isDarkMode, isDark)
        .sheet(item: Binding(
            get: { userPresentation.page == .log ? .log : nil },
            set: { userPresentation.page = $0 }
        )) { _ in
            NavigationStack {
                LogView(onBack: { userPresentation.page = nil }, showsHeader: false)
                    .navigationTitle("运行日志")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { userPresentation.page = nil }
                        }
                    }
            }
            .environment(\.appColors, colors)
            .environment(\.isDarkMode, isDark)
            .preferredColorScheme(academic.appearance.colorScheme)
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showWidgetGuide, onDismiss: {
            // 手动滑下关闭（非点击「不再提示」）：记录关闭时间，一周（168 小时）后再提醒
            WidgetGuideStore.markSnoozed()
        }) {
            WidgetGuideSheet(
                onGoAdd: {
                    WidgetGuideStore.markSnoozed()
                    showWidgetGuide = false
                    tab = 2
                    var nextPath = NavigationPath()
                    nextPath.append(MineDestination.detailedSettings)
                    nextPath.append(MineDestination.widgetSettings)
                    minePath = nextPath
                },
                onNeverRemind: {
                    WidgetGuideStore.markSeen()
                    showWidgetGuide = false
                }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(academic.appearance.colorScheme)
        }
        .overlay { flowDialogs }
        .modifier(ShowerDialogsModifier(flow: flow))
        .overlay {
            if let prompt = greetingCenter.prompt {
                GreetingCardModal(
                    prompt: prompt,
                    onDismiss: {
                        greetingCenter.dismiss()
                        // 同一天还命中另一个提醒时（生日 + 节日），关闭后再判定一次
                        checkGreetingAfterDelay(delayMs: 650)
                    }
                )
                .transition(.opacity)
                .zIndex(90)
            }
        }
        .overlay { toastLayer }
        .alert(
            "趣智校园登录已失效",
            isPresented: Binding(
                get: { session.kickedReason != nil },
                set: { if !$0 { _ = session.consumeKickReason() } }
            )
        ) {
            Button("确定", role: .cancel) { _ = session.consumeKickReason() }
        } message: {
            Text("趣智校园账户已在别处登录，请重新登录。")
                .multilineTextAlignment(.center)
        }
        .alert(
            "发现新版本 v\(updateMonitor.availableVersion ?? "")",
            isPresented: Binding(
                get: { updateMonitor.showUpdatePopup },
                set: { if !$0 { updateMonitor.markPopupRead() } }
            )
        ) {
            Button("知道了", role: .cancel) { updateMonitor.markPopupRead() }
        } message: {
            Text("当前版本为 v\(updateMonitor.currentVersion)，前往「我的 → 版本」可查看更新详情。")
        }
        .task(id: scenePhase) {
            if scenePhase == .background {
                // 下次从后台回到前台视为「下次打开 App」
                if hasWidgetGuideMilestone {
                    WidgetGuideStore.markEligibleIfNeeded(sessionToken: launchSessionToken)
                    launchSessionToken = UUID().uuidString
                }
                return
            }
            guard scenePhase == .active else { return }
            consumeAppDestination()
            syncWidgetGuideEligibility()
            await checkWidgetGuideIfNeeded()
            await updateMonitor.checkSilentlyIfNeeded()
            await runSilentRefresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30 * 60))
                guard !Task.isCancelled else { break }
                await updateMonitor.checkSilentlyIfNeeded()
                await runSilentRefresh()
            }
        }
        .onChange(of: hasWidgetGuideMilestone) { _, met in
            if met {
                WidgetGuideStore.markEligibleIfNeeded(sessionToken: launchSessionToken)
            }
        }
        .onChange(of: widgets.destinationRevision) { _, _ in
            consumeAppDestination()
        }
        .onAppear {
            checkGreetingAfterDelay()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                checkGreetingAfterDelay()
            }
        }
        .onChange(of: academic.timetable?.updatedAt) { _, _ in
            checkGreetingAfterDelay(delayMs: 650)
        }
        .modifier(ShowerLifecycleModifier(
            session: session,
            flow: flow,
            store: store,
            scanner: scanner,
            deduct: deduct,
            kickWatch: kickWatch,
            notifications: notifications,
            widgets: widgets,
            scenePhase: scenePhase,
            wireProviders: wireShowerProviders,
            startServices: { refreshBalancesImmediately in
                await startShowerServices(refreshBalancesImmediately: refreshBalancesImmediately)
            },
            resetNavigation: { lifePath = NavigationPath() },
            consumeNotificationDestination: consumeNotificationDestination,
            consumeWidgetNavigation: consumeWidgetNavigation,
            processWidgetCommand: processWidgetCommand,
            processNotificationActions: processNotificationActions,
            openActiveShowerFromLiveActivity: openActiveShowerFromLiveActivity,
            setMinimized: { showerMinimized = $0 }
        ))
    }

    /// 生日祝福与节日提醒共用一个判定入口；节日不依赖学籍，未登录也要判定
    private func checkGreetingAfterDelay(delayMs: Int = 350) {
        let tt = academic.timetable
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delayMs))
            if flow.activeOrder != nil && !showerMinimized { return }
            greetingCenter.check(timetable: tt)
        }
    }

    // MARK: - 小组件引导检查

    private var hasWidgetGuideMilestone: Bool {
        academic.hasCredential
            || session.isLoggedIn
            || ecard.isLoggedIn
            || (ecard.queryMode == .publicQuery && ecard.reading != nil)
    }

    private func syncWidgetGuideEligibility() {
        if hasWidgetGuideMilestone {
            WidgetGuideStore.markEligibleIfNeeded(sessionToken: launchSessionToken)
        }
    }

    private var canPresentWidgetGuideNow: Bool {
        guard !showWidgetGuide else { return false }
        // 正在全屏用水，或已有挤号/版本更新/日志弹窗时不撞车，顺延到下次打开再检查
        if flow.activeOrder != nil && !showerMinimized { return false }
        if session.kickedReason != nil || updateMonitor.showUpdatePopup { return false }
        if userPresentation.page != nil { return false }
        return true
    }

    private func checkWidgetGuideIfNeeded() async {
        guard canPresentWidgetGuideNow,
              WidgetGuideStore.shouldCheckOnSession(launchSessionToken) else { return }
        let added = await WidgetGuideStore.fetchAddedWidgetKinds()
        if !added.isEmpty {
            WidgetGuideStore.markSeen()
            return
        }
        guard canPresentWidgetGuideNow else { return }
        showWidgetGuide = true
    }

    // MARK: - 统一静默刷新通道

    /// 课表、趣智校园余额、宿舍电费共用同一个触发器与同一个 15 分钟节流，
    /// 是否执行由「详细设置 → 打开时静默刷新」里的三个开关决定。
    private func runSilentRefresh() async {
        guard SilentRefreshGate.shared.shouldRun() else { return }
        async let timetable: Void = academic.silentRefresh()
        async let balance: Void = store.refreshBalanceSilently()
        async let electricity: Void = EcardStore.shared.refreshSilentlyIfNeeded()
        _ = await (timetable, balance, electricity)
    }

    // MARK: - 趣智校园服务装配

    private func wireShowerProviders() {
        scanner.activeSession = flow.ble
        flow.peripheralProvider = { [scanner] sn in scanner.peripheral(forSn: sn) }
        flow.centralProvider = { [scanner] in scanner.manager }
        flow.deviceInfoProvider = { [store] sn in store.deviceInfos[sn] }
        flow.peripheralLocator = { [scanner] sn, timeout in
            if let p = scanner.peripheral(forSn: sn) { return p }
            scanner.start()
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if let p = scanner.peripheral(forSn: sn) { return p }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            return scanner.peripheral(forSn: sn)
        }
        store.onBillsLoaded = { [weak flow] bills in _ = flow?.reconcileLoadedBills(bills) }
        deduct.onBillsChanged = { [weak store] in Task { await store?.reload(afterCurrent: true) } }
    }

    private func startShowerServices(refreshBalancesImmediately: Bool = false) async {
        flow.resetForCurrentSession()
        wireShowerProviders()
        store.resetForCurrentSession()
        kickWatch.start()
        flow.startOrderWatch()
        // 余额/账单、个人信息、未支付账单并行拉取，不再互相阻塞
        // 初次登录与重新登录必须立即拉取余额；冷启动仍交给统一静默刷新通道
        async let billsLoad: Void = store.loadIfNeeded(refreshBalances: refreshBalancesImmediately)
        async let profileLoad: Void = store.loadProfileIfNeeded()
        async let unpaidLoad: Void = deduct.load()
        async let settleLoad = flow.reconcileSettlements()
        _ = await (billsLoad, profileLoad, unpaidLoad, settleLoad)
        await processNotificationActions()
        await processWidgetCommand()
        widgets.sync(store: store, flow: flow, scanner: scanner, force: true)
    }

    // MARK: - Toast / 通知 / 小组件导航

    private struct ToastItem: Identifiable {
        let id: UUID
        let message: String
    }

    /// 设置页等全局提示优先于用水提示，两者共用同一个气泡组件
    private var toastItem: ToastItem? {
        if let message = appToasts.message, !message.isEmpty {
            return ToastItem(id: appToasts.revision, message: message)
        }
        if let message = flow.toast, !message.isEmpty {
            return ToastItem(id: flow.toastRevision, message: message)
        }
        return nil
    }

    @ViewBuilder private var toastLayer: some View {
        VStack {
            if let item = toastItem {
                WtsToast(message: item.message)
                    .padding(.top, 60)
                    // 先光栅化成一层，位移/淡入淡出只做图层变换，不再逐帧重绘文字与图标
                    .drawingGroup()
                    // 边距与宽度上限放在光栅化之外：超长文案（「已绑定寝室：龙川北苑-3号楼南-3层-320」）要能截断
                    .padding(.horizontal, 24)
                    .frame(maxWidth: 420, alignment: .center)
                    .id(item.id)
                    .transition(
                        .asymmetric(
                            insertion: .offset(y: -200).combined(with: .opacity),
                            // 收起只做向上位移、不淡出，气泡是滑回屏幕上方而不是原地消失
                            removal: .offset(y: -200)
                        )
                    )
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.container, edges: .top)
        .allowsHitTesting(false)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: toastItem?.id)
    }

    private func consumeNotificationDestination() {
        guard let target = notifications.destinationTab else { return }
        showerMinimized = true
        tab = 1
        lifePath = NavigationPath()
        if target == 1 {
            lifePath.append(LifeRoute.showerBills)
        } else {
            lifePath.append(LifeRoute.showerDevices)
        }
        notifications.destinationTab = nil
    }

    @MainActor private func consumeAppDestination() {
        guard let dest = widgets.pendingDestination else { return }
        widgets.pendingDestination = nil
        userPresentation.page = nil
        showerMinimized = true
        switch dest {
        case .timetable:
            tab = 0
            lifePath = NavigationPath()
        case .life(let anchor):
            tab = 1
            lifePath = NavigationPath()
            if let anchor {
                lifeScrollAnchor = anchor
                lifeScrollRevision = UUID()
            }
        case .showerDevices:
            tab = 1
            lifePath = NavigationPath()
            if session.isLoggedIn {
                lifePath.append(LifeRoute.showerDevices)
            }
        case .showerBills:
            tab = 1
            lifePath = NavigationPath()
            if session.isLoggedIn {
                lifePath.append(LifeRoute.showerBills)
            }
        }
    }

    @MainActor @discardableResult private func consumeWidgetNavigation() -> Bool {
        guard let action = widgets.consumeNavigation() else { return false }
        guard !flow.controlBusy, !handlingWidget else {
            widgets.pendingDeviceSN = nil
            widgets.pendingBillID = nil
            return true
        }
        userPresentation.page = nil
        showerMinimized = true
        tab = 1
        lifePath = NavigationPath()
        if action == .bills || action == .billDetail {
            lifePath.append(LifeRoute.showerBills)
        } else {
            lifePath.append(LifeRoute.showerDevices)
            if !scanner.isScanning { scanner.start() }
        }
        return true
    }

    @MainActor private func processWidgetCommand() async {
        if consumeWidgetNavigation() { return }
        guard let request = widgets.command else { return }
        guard UIApplication.shared.applicationState == .active else { return }
        guard !handlingWidget, !flow.controlBusy else { return }
        handlingWidget = true
        defer { handlingWidget = false }
        userPresentation.page = nil
        if request.kind == .refreshNearby || request.kind == .start {
            showerMinimized = true
            tab = 1
            lifePath = NavigationPath()
            lifePath.append(LifeRoute.showerDevices)
        }
        wireShowerProviders()
        _ = await widgets.process(store: store, flow: flow, scanner: scanner)
        if request.kind == .start, flow.activeOrder?.snCode == request.sn {
            flow.setUsePageVisible(true, reason: "组件开启完成")
        }
        widgets.sync(store: store, flow: flow, scanner: scanner, force: true)
    }

    @MainActor
    private func processNotificationActions() async {
        guard UIApplication.shared.applicationState == .active, !handlingNotification else { return }
        handlingNotification = true
        defer { handlingNotification = false }
        while UIApplication.shared.applicationState == .active, let action = notifications.actions.first {
            guard await flow.handleNotification(action) else { return }
            notifications.consume(action.id)
            if !action.stop, flow.activeOrder?.snCode == action.target.snCode {
                showerMinimized = false
            }
        }
    }

    private func deductAllUnpaid() async {
        let summary = await deduct.deductAll()
        guard let s = summary else {
            flow.toast = "没有可补扣的账单，或正在处理另一笔代扣"
            flow.clearError()
            return
        }
        flow.clearError()
        if s.unknown > 0 && s.ok == 0 && s.failed == 0 {
            flow.toast = "补扣结果未知，请下拉刷新确认后再操作"
        } else if s.unknown > 0 {
            flow.toast = "成功 \(s.ok) 笔、失败 \(s.failed) 笔、\(s.unknown) 笔结果未知"
        } else if s.failed == 0 {
            flow.toast = "补扣成功，再试一次开阀"
        } else if s.ok == 0 {
            flow.toast = s.firstFailReason ?? "补扣失败，请到账单页重试"
        } else {
            flow.toast = "成功 \(s.ok) 笔、失败 \(s.failed) 笔"
        }
        await store.reload(afterCurrent: true)
    }

    private func minimizeShower() {
        showerMinimized = true
        flow.toast = "已收起用水界面，用水仍在继续"
    }

    @MainActor
    private func openActiveShowerFromLiveActivity() async {
        guard widgets.shouldOpenActiveShower else { return }
        widgets.shouldOpenActiveShower = false
        userPresentation.page = nil
        if flow.activeOrder != nil {
            flow.setUsePageVisible(true, reason: "实时活动返回")
        } else if let record = flow.restoredOrders.first {
            await flow.resume(record: record)
            if flow.activeOrder != nil {
                flow.setUsePageVisible(true, reason: "实时活动恢复订单")
            }
        }
    }

    @ViewBuilder
    private var flowDialogs: some View {
        ZStack {
            if let message = widgets.operationMessage, !flow.isStarting,
               flow.errorMessage == nil, flow.bleConfirmDevice == nil {
                OpeningDialogView(progress: message, title: "正在处理")
            }
            if flow.isStarting {
                OpeningDialogView(progress: flow.openingText)
            }
            if let msg = flow.errorMessage {
                ShowerErrorDialogView(
                    message: msg,
                    kind: flow.errorKind,
                    unpaid: deduct.deductibleBills,
                    deducting: deduct.deductingConsumeDate != nil,
                    onDeductAll: { Task { await deductAllUnpaid() } },
                    onDismiss: { flow.clearError() }
                )
            }
        }
    }
}

private struct ShowerDialogsModifier: ViewModifier {
    @ObservedObject var flow: ShowerFlow

    func body(content: Content) -> some View {
        content
            .alert(
                "尝试蓝牙开启？",
                isPresented: Binding(
                    get: { flow.bleConfirmDevice != nil },
                    set: { if !$0 { flow.dismissBleConfirm() } }
                ),
                presenting: flow.bleConfirmDevice
            ) { device in
                Button("取消", role: .cancel) { flow.dismissBleConfirm() }
                Button("蓝牙开启") { Task { await flow.confirmBleOpen(device: device) } }
            } message: { _ in
                Text("云端开启失败。若设备支持蓝牙控制，请靠近设备后重试。")
            }
            .alert(
                "热水器已自动关闭",
                isPresented: Binding(
                    get: { flow.autoClose != nil && flow.autoClose?.loading == false },
                    set: { if !$0 { flow.dismissAutoClose() } }
                )
            ) {
                Button("知道了") { flow.dismissAutoClose() }
            } message: {
                if let n = flow.autoClose {
                    let m = n.elapsedSeconds / 60, s = n.elapsedSeconds % 60
                    let elapsed = m > 0 ? "\(m)分\(s)秒" : "\(s)秒"
                    Text("\(n.deviceName) 已用 \(elapsed)，消费 \(n.consumed.map { MoneyFormat.withSymbol($0) } ?? "待结算")")
                }
            }
    }
}

private struct ShowerLifecycleModifier: ViewModifier {
    @ObservedObject var session: Session
    @ObservedObject var flow: ShowerFlow
    @ObservedObject var store: AppDataStore
    @ObservedObject var scanner: BLEScanner
    @ObservedObject var deduct: DeductService
    @ObservedObject var kickWatch: KickWatch
    @ObservedObject var notifications: AppNotifications
    @ObservedObject var widgets: WidgetBridge
    let scenePhase: ScenePhase

    let wireProviders: () -> Void
    let startServices: (Bool) async -> Void
    let resetNavigation: () -> Void
    let consumeNotificationDestination: () -> Void
    let consumeWidgetNavigation: () -> Bool
    let processWidgetCommand: () async -> Void
    let processNotificationActions: () async -> Void
    let openActiveShowerFromLiveActivity: () async -> Void
    let setMinimized: (Bool) -> Void

    func body(content: Content) -> some View {
        content
            .task {
                ShowerActivityManager.shared.endOrphansAtLaunch()
                if Prefs.notifyEnabled { _ = await AppNotifications.shared.requestPermission() }
                flow.refreshInUseNotifications()
                wireProviders()
                if session.isLoggedIn {
                    await startServices(false)
                }
            }
            .onChange(of: session.isLoggedIn) { _, loggedIn in
                if loggedIn {
                    store.resetForCurrentSession()
                    Task { await startServices(true) }
                } else {
                    kickWatch.stop()
                    flow.reset()
                    deduct.reset()
                    store.cancelRequests()
                    scanner.stop()
                    resetNavigation()
                    widgets.sync(store: store, flow: flow, scanner: scanner, force: true)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { widgets.enteredBackground() }
                if session.isLoggedIn {
                    widgets.sync(store: store, flow: flow, scanner: scanner, force: true)
                }
                if phase != .active { flow.stopOrderWatch() }
                guard phase == .active, session.isLoggedIn else { return }
                Task {
                    await kickWatch.probeNow()
                    await openActiveShowerFromLiveActivity()
                    await processWidgetCommand()
                    await processNotificationActions()
                    await AppNotifications.shared.refreshAuthorization()
                    await flow.reconcileOnResume()
                    await flow.reconcileSettlements()
                    await store.reload(afterCurrent: true, refreshBalances: false)
                    flow.startOrderWatch()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                guard session.isLoggedIn else { return }
                Task {
                    await openActiveShowerFromLiveActivity()
                    await processWidgetCommand()
                    await processNotificationActions()
                }
            }
            .modifier(ShowerSyncModifier(
                session: session,
                flow: flow,
                store: store,
                scanner: scanner,
                notifications: notifications,
                widgets: widgets,
                consumeNotificationDestination: consumeNotificationDestination,
                consumeWidgetNavigation: consumeWidgetNavigation,
                processWidgetCommand: processWidgetCommand,
                processNotificationActions: processNotificationActions,
                openActiveShowerFromLiveActivity: openActiveShowerFromLiveActivity,
                setMinimized: setMinimized
            ))
    }
}

private struct ShowerSyncModifier: ViewModifier {
    @ObservedObject var session: Session
    @ObservedObject var flow: ShowerFlow
    @ObservedObject var store: AppDataStore
    @ObservedObject var scanner: BLEScanner
    @ObservedObject var notifications: AppNotifications
    @ObservedObject var widgets: WidgetBridge

    let consumeNotificationDestination: () -> Void
    let consumeWidgetNavigation: () -> Bool
    let processWidgetCommand: () async -> Void
    let processNotificationActions: () async -> Void
    let openActiveShowerFromLiveActivity: () async -> Void
    let setMinimized: (Bool) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: widgets.shouldOpenActiveShower) { _, shouldOpen in
                guard shouldOpen else { return }
                Task { await openActiveShowerFromLiveActivity() }
            }
            .onChange(of: notifications.actions) { _, _ in
                guard session.isLoggedIn else { return }
                Task { await processNotificationActions() }
            }
            .onChange(of: widgets.command) { _, _ in
                guard session.isLoggedIn else { return }
                if !consumeWidgetNavigation() { Task { await processWidgetCommand() } }
            }
            .onReceive(store.objectWillChange.throttle(for: .milliseconds(300), scheduler: RunLoop.main, latest: true).receive(on: RunLoop.main)) { _ in
                if session.isLoggedIn { widgets.sync(store: store, flow: flow, scanner: scanner) }
            }
            .onReceive(flow.objectWillChange.throttle(for: .milliseconds(300), scheduler: RunLoop.main, latest: true).receive(on: RunLoop.main)) { _ in
                if session.isLoggedIn { widgets.sync(store: store, flow: flow, scanner: scanner) }
            }
            .onReceive(scanner.$devices.throttle(for: .seconds(2), scheduler: RunLoop.main, latest: true).receive(on: RunLoop.main)) { _ in
                if session.isLoggedIn { widgets.sync(store: store, flow: flow, scanner: scanner) }
            }
            .onChange(of: scanner.isScanning) { _, scanning in
                if !scanning, session.isLoggedIn { widgets.sync(store: store, flow: flow, scanner: scanner, force: true) }
            }
            .onChange(of: notifications.settingsRevision) { _, _ in flow.refreshInUseNotifications() }
            .onChange(of: notifications.destinationTab) { _, _ in consumeNotificationDestination() }
            .onChange(of: flow.isStarting) { _, busy in
                guard !busy, session.isLoggedIn else { return }
                widgets.sync(store: store, flow: flow, scanner: scanner, force: true)
                Task { await processNotificationActions() }
                Task { await processWidgetCommand() }
            }
            .onChange(of: flow.isStopping) { _, busy in
                guard !busy, session.isLoggedIn else { return }
                widgets.sync(store: store, flow: flow, scanner: scanner, force: true)
                Task { await processNotificationActions() }
                Task { await processWidgetCommand() }
            }
            .onChange(of: flow.settlementRevision) { _, _ in
                if session.isLoggedIn { widgets.sync(store: store, flow: flow, scanner: scanner, force: true) }
            }
            .onChange(of: flow.billSourceRevision) { _, _ in
                if session.isLoggedIn { Task { await store.reload(afterCurrent: true) } }
            }
            .onChange(of: store.loading) { _, loading in
                if !loading, session.isLoggedIn { widgets.sync(store: store, flow: flow, scanner: scanner, force: true) }
            }
            .onChange(of: flow.restoredOrders) { _, _ in
                if session.isLoggedIn { flow.startOrderWatch() }
            }
            .onChange(of: flow.activeOrder?.snCode) { _, _ in
                if flow.activeOrder != nil {
                    WidgetSharedStore.followLastDevice(owner: AppNotifications.accountKey)
                }
                if session.isLoggedIn { widgets.sync(store: store, flow: flow, scanner: scanner, force: true) }
                setMinimized(false)
            }
            .task(id: flow.toastRevision) {
                let revision = flow.toastRevision
                guard let msg = flow.toast, !msg.isEmpty else { return }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard !Task.isCancelled, flow.toastRevision == revision else { return }
                flow.toast = nil
            }
    }
}
