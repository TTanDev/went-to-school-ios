import CoreBluetooth
import SwiftUI

/// 主界面 —— 逐条对照 Android 的 `MainScreen.kt`。
///
/// 结构（自上而下）：
/// ```
/// 淋浴 / Hualala             [编辑] [扫码] [刷新]
/// 使用中的设备 / 上次使用设备
/// 常用设备
/// 附近设备                          一卡通余额 ¥55.46
/// 🏠 已筛选：3层-320  取消筛选
/// ● 扫描中...                ●强 ●中 ●弱
/// [设备卡片…]
/// ```
struct ShowerDevicesView: View {
    @ObservedObject private var widgets = WidgetBridge.shared
    @EnvironmentObject private var session: Session
    @Environment(\.appColors) private var colors

    /// 扫描器由 MainTabView 持有：首页要展示列表，「我的 → 绑定寝室」也要读附近设备，
    /// 两个页面必须共用同一份扫描结果（各建一个会重复扫描、结果还不一致）
    @ObservedObject var scanner: BLEScanner
    /// 账单/余额缓存，同样由容器持有
    @ObservedObject var store: AppDataStore
    /// 由 MainTabView 注入，用水页也在那一层切换
    @ObservedObject var flow: ShowerFlow
    let onResumeOrder: () -> Void

    @State private var resolving: Set<String> = []
    @State private var detailDevice: DeviceInfo?
    @State private var deviceDetailTask: Task<Void, Never>?
    @State private var showQr = false
    @State private var homeLayout = HomeDeviceLayout()
    @State private var layoutOwner = ""

    /// 寝室筛选条件（ViewModel 的等价物：改完要立刻刷新列表）
    @AppStorage("boundRoom") private var boundRoom = ""
    /// 下拉刷新中
    @State private var refreshing = false

    // MARK: - 派生

    /// 能解析出 snCode 的设备（解析不出来的不是这批水表）
    private var scanned: [DiscoveredPeripheral] {
        scanner.devices.filter { device in
            guard let sn = device.parsedSnCode else { return false }
            return store.deviceInfos[sn] != nil
        }
    }

    /// 按寝室筛选后的列表
    private var filtered: [DiscoveredPeripheral] {
        guard !boundRoom.isEmpty else { return scanned }
        return scanned.filter { d in
            let sn = d.parsedSnCode ?? ""
            let name = store.deviceInfos[sn]?.deviceName ?? d.name
            return DeviceInfo.inSameRoom(boundKey: boundRoom, deviceName: name)
        }
    }

    /// 余额：真实余额优先（一卡通 > 钱包），否则本地估算
    private var displayBalance: Double? {
        if BalanceEstimator.hasRealBalance { return BalanceEstimator.realBalance }
        return store.balanceBillsLoaded ? BalanceEstimator.estimate(store.balanceBills) : nil
    }

    private var balanceText: String {
        guard let b = displayBalance else { return "\(BalanceEstimator.title) ¥ —" }
        return "\(BalanceEstimator.title) \(BalanceEstimator.format(b))"
    }

    private var homeOwner: String {
        guard session.isLoggedIn, !session.userId.isEmpty, !session.projectId.isEmpty, !session.accountId.isEmpty else { return "" }
        return "\(session.userId):\(session.projectId):\(session.accountId)"
    }

    private var displayedSections: [HomeDeviceSection] {
        // 二开：分区锁死 —— 移除上次使用设备，常用设备置顶，顺序固定不可排序/隐藏
        homeLayout.sections.filter { $0 != .lastUsed }
    }

    var body: some View {
        List {
            if !flow.restoredOrders.isEmpty {
                Section("使用中的设备") {
                    ForEach(flow.restoredOrders, id: \.snCode) { record in
                        restoredOrderRow(
                            record,
                            isCurrent: flow.activeOrder?.snCode == record.snCode
                        )
                    }
                }
            }
            ForEach(displayedSections) { section in
                Section {
                    homeSectionContent(section)
                } header: {
                    homeSectionHeader(section)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("使用设备")
        .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarTrailing) {
                        // 二开：两个按钮共用一个长胶囊气泡底，避免图标散在两边
                        HStack(spacing: 14) {
                        Button {
                            showQr = true
                        } label: {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(colors.textPrimary)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("扫码绑定设备")
                        Button {
                            Task {
                                await refreshAll()
                                if flow.activeOrder == nil { scanner.start() }
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(colors.textPrimary)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .disabled(refreshing)
                        .accessibilityLabel("刷新附近设备")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(colors.solidSurface, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(colors.border, lineWidth: 0.8)
                    )
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        HStack(spacing: 14) {
                            Button {
                                showQr = true
                            } label: {
                                Image(systemName: "qrcode.viewfinder")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(colors.textPrimary)
                                    .frame(width: 36, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("扫码绑定设备")
                            Button {
                                Task {
                                    await refreshAll()
                                    if flow.activeOrder == nil { scanner.start() }
                                }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(colors.textPrimary)
                                    .frame(width: 36, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .disabled(refreshing)
                            .accessibilityLabel("刷新附近设备")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(colors.solidSurface, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(colors.border, lineWidth: 0.8)
                        )
                    }
                }
            }
        .refreshable {
            await refreshAll()
            scanner.start()
        }
        .fullScreenCover(isPresented: $showQr) {
            QrScanView { sn in
                showQr = false
                if !sn.isEmpty { Task { await bindBySn(sn) } }
            } onCancel: {
                showQr = false
            }
        }
        .task {
            // 关键：让扫描器把连接事件转发给业务会话（iOS 只能有一个 central）
            scanner.activeSession = flow.ble
            // ⚠️ 首次进页面才拉账单；之后切回来直接复用容器里的缓存
            await store.loadIfNeeded()
            guard !Task.isCancelled else { return }
            // ⚠️ 只在**还没有扫到设备**时才启动扫描。
            // 之前每次切回首页都重新 start()，而 start() 会清空列表，
            // 于是设备先闪回广播名（KLCXKJ-Water）再变回房间名。
            // Android 那边是下拉刷新才重新扫描。
            //
            // ⚠️ 但**不能**再拿「使用中订单非空」当跳过条件：
            // 冷启动时只要有活跃订单就永远不扫描，用户点「恢复」时缓存里没有
            // `CBPeripheral`，蓝牙表根本连不上——真机上表现为「点多少次恢复都失败」。
            // 进入「使用设备」页时主动轮询一次附近蓝牙
            if !scanner.isScanning { scanner.start() }
            for device in scanner.devices {
                if let sn = device.parsedSnCode { await resolveDevice(sn) }
            }
        }
        .onChange(of: scanner.devices) { list in
            for d in list {
                guard let sn = d.parsedSnCode else { continue }
                guard store.deviceInfos[sn] == nil, !resolving.contains(sn) else { continue }
                resolving.insert(sn)
                Task { await resolveDevice(sn) }
            }
        }
        .task(id: homeOwner) {
            let owner = homeOwner
            homeLayout = HomeDeviceLayoutStore.read(owner: owner)
            layoutOwner = owner
        }
        .onChange(of: homeOwner) { _ in
            detailDevice = nil
            deviceDetailTask?.cancel()
        }
        .onDisappear {
            scanner.stop()
            deviceDetailTask?.cancel()
        }
        // 二开：设备详情原生抽屉
        .sheet(isPresented: Binding(
            get: { detailDevice != nil },
            set: { if !$0 { detailDevice = nil; deviceDetailTask?.cancel() } }
        )) {
            if let d = detailDevice {
                DeviceDetailSheetView(
                    device: d,
                    isActive: isDeviceActive(d),
                    isOwner: flow.isOwnerFor(d.snCode ?? ""),
                    onDismiss: { detailDevice = nil },
                    onConfirm: { confirmOpen(d) },
                    isFavorite: favoriteDevice(d).flatMap { homeLayout.favorite(matching: $0) } != nil,
                    onFavorite: { toggleFavorite(d) }
                )
            }
        }
        .task { openWidgetDevice() }
        .onChange(of: widgets.pendingDeviceSN) { _ in openWidgetDevice() }
    }

    private func homeSectionHeader(_ section: HomeDeviceSection) -> some View {
        HStack(spacing: 0) {
            Text(section.title)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if section == .nearby {
                Text(balanceText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func homeSectionContent(_ section: HomeDeviceSection) -> some View {
        switch section {
        case .lastUsed:
            if Prefs.lastDeviceSnCode.isEmpty {
                Text("暂无使用记录")
                    .font(.system(size: 13))
                    .foregroundStyle(colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                lastDeviceCard
            }
        case .favorites:
            if homeLayout.favorites.isEmpty {
                Text("在附近设备的详情里点收藏添加")
                    .font(.system(size: 13))
                    .foregroundStyle(colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(homeLayout.favorites) { favorite in
                favoriteRow(favorite)
            }
        case .nearby:
            if !boundRoom.isEmpty { boundRoomRow }
            if scanner.isScanning { scanningRow }
            if filtered.isEmpty && !scanner.isScanning { emptyHint }
            ForEach(filtered, id: \.id) { device in deviceRow(device) }
        }
    }

    // MARK: - 使用中的设备

    // MARK: - 上次使用设备

    /// 已落盘、但未进入使用页的订单（App 重启 / 被挤号重登后的恢复入口）。
    ///
    /// ⚠️ 这张卡不能省：没有它，用户重开 App 后**完全不知道水还在流**，
    /// 也找不到关阀入口——只能等账单出来才知道被扣了钱。
    private func restoredOrderRow(_ record: ActiveOrderRecord, isCurrent: Bool = false) -> some View {
        HStack(spacing: 14) {
            DeviceGlyph(
                emoji: record.deviceEmoji.isEmpty ? "🚿" : record.deviceEmoji,
                boxSize: 48,
                cornerRadius: 14,
                emojiSize: 22,
                iconSize: 26,
                background: DeviceGlyph.background(for: record.deviceEmoji, defaultColor: colors.accent)
            )

            VStack(alignment: .leading, spacing: 4) {
                TailEllipsisText(
                    text: record.deviceName.isEmpty ? "热水器" : record.deviceName,
                    fontSize: 15,
                    weight: .semibold,
                    color: colors.textPrimary
                )
                HStack(spacing: 8) {
                    Text("使用中")
                        .font(.system(size: 11))
                        .foregroundStyle(colors.warning)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(colors.activeBg)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Text("点击恢复订单")
                        .font(.system(size: 12))
                        .foregroundStyle(colors.textSecondary)
                }
            }
            Spacer(minLength: 0)

            Button("恢复") {
                if isCurrent {
                    onResumeOrder()
                } else {
                    Task {
                        await flow.resume(record: record)
                        if flow.activeOrder?.snCode == record.snCode { onResumeOrder() }
                    }
                }
            }
            .buttonStyle(AccentButtonStyle(colors: colors))
        }
        .padding(.vertical, 4)
    }

    private var lastDeviceCard: some View {
        quickDeviceCard(
            name: Prefs.lastDeviceName.isEmpty ? "热水器" : Prefs.lastDeviceName,
            mac: Prefs.lastDeviceMac,
            emoji: Prefs.lastDeviceEmoji
        ) {
            Button("开始") {
                Task { await startLastDevice() }
            }
            .buttonStyle(AccentButtonStyle(colors: colors))
        }
    }

    private func favoriteRow(_ favorite: HomeFavoriteDevice) -> some View {
        Button {
            openFavorite(favorite)
        } label: {
            quickDeviceCard(name: favorite.name, mac: favorite.macAddress, emoji: favorite.emoji) {
                // 排序按钮已清；星标 = 从常用设备移除
                HomeFavoriteButton(selected: true) {
                    updateHomeLayout { $0.removeFavorite(favorite.id) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func quickDeviceCard<Actions: View>(name: String, mac: String, emoji: String,
                                                @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 14) {
            DeviceGlyph(
                emoji: emoji,
                boxSize: 48,
                cornerRadius: 14,
                emojiSize: 22,
                iconSize: 26,
                background: DeviceGlyph.background(for: emoji)
            )

            VStack(alignment: .leading, spacing: 4) {
                TailEllipsisText(
                    text: name,
                    fontSize: 15,
                    weight: .semibold,
                    color: colors.textPrimary
                )
                TailEllipsisText(
                    text: "MAC: \(mac)",
                    fontSize: 12,
                    color: colors.textSecondary
                )
            }
            Spacer(minLength: 0)

            actions()
        }
        .padding(.vertical, 4)
    }

    // MARK: - 附近设备

    private var boundRoomRow: some View {
        HStack(spacing: 8) {
            Text("🏠 已筛选：\(DeviceInfo.roomKey(boundRoom) ?? boundRoom)")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(colors.accent)
            Button {
                boundRoom = ""
                Prefs.boundRoom = ""
                flow.toast = "已取消寝室筛选"
            } label: {
                Text("取消筛选")
                    .font(.system(size: 12))
                    .foregroundStyle(colors.textSecondary)
            }
            .buttonStyle(InstantButtonStyle())
            Spacer()
        }
    }

    private var scanningRow: some View {
        HStack {
            HStack(spacing: 8) {
                ProgressView()
                    .tint(colors.accent)
                    .scaleEffect(0.65)
                    .frame(width: 14, height: 14)
                Text("扫描中...")
                    .font(.system(size: 13))
                    .foregroundStyle(colors.textSecondary)
            }
            Spacer()
            HStack(spacing: 8) {
                LegendDot(color: colors.success, label: "强", textColor: colors.textSecondary)
                LegendDot(color: colors.warning, label: "中", textColor: colors.textSecondary)
                LegendDot(color: colors.danger, label: "弱", textColor: colors.textSecondary)
            }
        }
    }

    private var emptyHint: some View {
        Text(boundRoom.isEmpty ? "未发现附近设备" : "未找到寝室内的设备")
            .font(.system(size: 14))
            .foregroundStyle(colors.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(32)
    }

    private func deviceRow(_ d: DiscoveredPeripheral) -> some View {
        Button { openDetail(d.parsedSnCode ?? "") } label: {
            nearbyCard(d) { navigationChevron }
        }
        .buttonStyle(.plain)
    }

    private var navigationChevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(colors.textSecondary)
            .frame(width: 36, height: 36)
    }

    private func nearbyCard<Actions: View>(_ d: DiscoveredPeripheral,
                                            @ViewBuilder actions: () -> Actions) -> some View {
        let sn = d.parsedSnCode ?? ""
        let info = store.deviceInfos[sn]
        let sigColor: Color = d.rssi >= -70 ? colors.success
            : (d.rssi >= -85 ? colors.warning : colors.danger)
        // ⚠️ 文案照搬 Android `NearbyDevice.signalText`：`"信号强度: $rssi dBm"`
        // ——就是这一句，不要自己改成「强/中/弱」之类的说法
        let sigLabel = "信号强度: \(d.rssi) dBm"

        return HStack(spacing: 14) {
            DeviceGlyph(
                emoji: info?.typeEmoji ?? "🚿",
                boxSize: 48,
                cornerRadius: 14,
                emojiSize: 22,
                iconSize: 26,
                background: info.map { $0.typeColor } ?? colors.accent
            )

            VStack(alignment: .leading, spacing: 5) {
                Text(info?.displayName ?? (d.name.isEmpty ? "未命名设备" : d.name))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(sigLabel)
                    .font(.system(size: 13))
                    .foregroundStyle(sigColor)
                Text("MAC: \(info?.macAddress ?? sn)")
                    .font(.system(size: 12))
                    .foregroundStyle(colors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            actions()
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 数据加载

    private func updateHomeLayout(_ change: (inout HomeDeviceLayout) -> Void) {
        let owner = homeOwner
        guard !owner.isEmpty, layoutOwner == owner else { return }
        var layout = homeLayout
        change(&layout)
        guard layout != homeLayout else { return }
        homeLayout = layout
        HomeDeviceLayoutStore.save(layout, owner: owner)
    }

    private func favoriteDevice(_ device: DeviceInfo) -> HomeFavoriteDevice? {
        HomeFavoriteDevice(snCode: device.snCode, macAddress: device.macAddress, projectId: device.projectId,
                           defaultProjectId: Int(session.projectId), isDrinkingWater: device.isDrinkingWater,
                           name: device.displayName, emoji: device.typeEmoji)
    }

    private func toggleFavorite(_ device: DeviceInfo) {
        guard let favorite = favoriteDevice(device) else {
            flow.toast = "设备信息未确认，暂无法收藏"
            return
        }
        updateHomeLayout { $0.toggleFavorite(favorite) }
    }

    private func openFavorite(_ favorite: HomeFavoriteDevice) {
        deviceDetailTask?.cancel()
        let generation = session.requestGeneration
        deviceDetailTask = Task {
            do {
                let result: DeviceInfo?
                if favorite.projectId != nil, let cached = store.deviceInfos[favorite.snCode],
                   let candidate = favoriteDevice(cached), favorite.matches(candidate),
                   favorite.matchesIdentity(sn: candidate.snCode, mac: candidate.macAddress) {
                    result = cached
                } else {
                    result = try await DeviceLookup.load(favorite.macAddress)
                }
                guard SessionWork.isCurrent(generation) else { return }
                guard let info = result else {
                    flow.toast = "获取设备信息失败，请重试"
                    return
                }
                guard let fresh = favoriteDevice(info), favorite.matches(fresh) else {
                    flow.toast = "设备信息已变化，请重新扫码或刷新附近设备"
                    return
                }
                guard favorite.accepts(fresh, explicitProjectId: info.projectId) else {
                    flow.toast = "设备项目待确认，请稍后重试"
                    return
                }
                updateHomeLayout { $0.confirmFavorite(favorite, with: fresh, explicitProjectId: info.projectId) }
                store.putDeviceInfo(info, sn: fresh.snCode)
                detailDevice = info
                await flow.refreshDeviceStatus(fresh.snCode)
            } catch {
                guard SessionWork.isCurrent(generation) else { return }
                flow.toast = LoginFeedback.message(error, fallback: "获取设备信息失败，请重试")
            }
        }
    }

    private func refreshAll() async {
        refreshing = true
        defer { refreshing = false }

        await store.reload()
        boundRoom = Prefs.boundRoom
    }

    /// 查台账。结果存在 `AppDataStore` 里（跨页面保留），
    /// 所以切走再切回来**不会**再显示一次广播名
    private func resolveDevice(_ sn: String) async {
        defer { resolving.remove(sn) }
        await store.deviceInfo(sn)
        // 台账拿到之后再问一次「这台有没有订单」——对照 Android `fetchInfo`：
        // 用使用码在键盘上开机后，这里能发现「已经有订单」，首页就会出现使用中卡片
        guard let info = store.deviceInfos[sn] else { return }
        scanner.register(info: info, advertisedSN: sn)
        if let ledgerSN = info.snCode { await flow.refreshDeviceStatus(ledgerSN) }
    }

    private func openDetail(_ sn: String) {
        deviceDetailTask?.cancel()
        // Android fetchDeviceInfo：缓存命中立即展示，查询占用不挡住点击反馈。
        if let info = store.deviceInfos[sn] {
            scanner.register(info: info, advertisedSN: sn)
            detailDevice = info
            deviceDetailTask = Task { if let ledgerSN = info.snCode { await flow.refreshDeviceStatus(ledgerSN) } }
            return
        }
        let generation = session.requestGeneration
        deviceDetailTask = Task {
            await store.deviceInfo(sn)
            guard SessionWork.isCurrent(generation) else { return }
            guard let info = store.deviceInfos[sn] else {
                flow.toast = store.deviceLookupMessages[sn] ?? "获取设备信息失败，请稍后重试"
                return
            }
            detailDevice = info
            scanner.register(info: info, advertisedSN: sn)
            if let ledgerSN = info.snCode { await flow.refreshDeviceStatus(ledgerSN) }
        }
    }

    private func openWidgetDevice() {
        guard let sn = widgets.pendingDeviceSN, !sn.isEmpty else { return }
        widgets.pendingDeviceSN = nil
        openDetail(sn)
    }

    /// 这台设备有没有活跃订单。
    ///
    /// ⚠️ 不能只比 `activeOrder`：那只是「使用页当前显示的那一单」，
    /// 同时开着两台时，另一台也是「使用中」，点它应该恢复而不是再开一次。
    private func isDeviceActive(_ device: DeviceInfo) -> Bool {
        let sn = device.snCode ?? ""
        guard !sn.isEmpty else { return false }
        return flow.restoredOrders.contains { $0.snCode == sn } || !flow.isOwnerFor(sn)
    }

    /// 详情弹窗里点了「开始使用」
    private func confirmOpen(_ device: DeviceInfo) {
        detailDevice = nil
        let sn = device.snCode ?? ""
        if let record = flow.restoredOrders.first(where: { $0.snCode == sn }) {
            if let recordProject = record.projectId, let projectId = device.projectId,
               projectId > 0, recordProject != String(projectId) {
                flow.toast = "设备所属项目已变化，请在官方 App 核对订单"
                return
            }
            // 已经在用：当前显示的那一单回使用页，其它单走恢复流程
            if flow.activeOrder?.snCode == sn {
                onResumeOrder()
            } else {
                Task {
                    await flow.resume(record: record)
                    if flow.activeOrder?.snCode == record.snCode { onResumeOrder() }
                }
            }
            return
        }
        let peripheral = scanner.peripheral(forSn: sn)
        let central = scanner.manager

        if device.needsBluetoothControl || Prefs.isBleDevice(sn) {
            guard peripheral != nil else {
                flow.toast = "这台是蓝牙表，需要先扫描到它才能连接"
                return
            }
        }
        Task {
            await flow.open(device: device, peripheral: peripheral, central: central)
            if flow.activeOrder?.snCode == sn { onResumeOrder() }
        }
    }

    /// 「上次使用设备」→ 开始。
    ///
    /// ⚠️ 这里**不需要扫描到设备**：普通 4G 表走云端，服务端推给设备就行。
    /// 只有蓝牙表（服务端标记 or 用户确认过）才必须有连接对象——那种情况才提示去附近设备里选。
    private func startLastDevice() async {
        let sn = Prefs.lastDeviceSnCode
        guard !sn.isEmpty else {
            flow.toast = "没有上次使用的设备"
            return
        }

        let info: DeviceInfo
        if let cached = store.deviceInfos[sn] {
            info = cached
        } else {
            do {
                guard let d = try await DeviceLookup.load(sn) else {
                    flow.toast = "未查询到该设备，请检查设备码"
                    return
                }
                await store.putDeviceInfo(d, sn: sn)
                info = d
            } catch {
                flow.toast = "获取设备信息失败：\(LoginFeedback.message(error))"
                return
            }
        }

        if info.needsBluetoothControl || Prefs.isBleDevice(sn) {
            guard let p = scanner.peripheral(forSn: sn), let central = scanner.manager else {
                flow.toast = "这台是蓝牙表，请从「附近设备」中选它（需要先扫描到）"
                return
            }
            await flow.open(device: info, peripheral: p, central: central)
        } else {
            // 云端通道，不需要连接对象
            await flow.open(device: info, peripheral: nil, central: nil)
        }
        if flow.activeOrder?.snCode == (info.snCode ?? sn) { onResumeOrder() }
    }

    /// 扫码绑定：扫到 snCode 后查台账并直接打开详情
    private func bindBySn(_ sn: String) async {
        deviceDetailTask?.cancel()
        let generation = session.requestGeneration
        await resolveDevice(sn)
        guard SessionWork.isCurrent(generation) else { return }
        guard let info = store.deviceInfos[sn] else {
            flow.toast = store.deviceLookupMessages[sn] ?? "未查询到该设备，请检查设备码"
            return
        }
        detailDevice = info
    }
}




