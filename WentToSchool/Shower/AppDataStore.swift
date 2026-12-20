import Combine
import Foundation

/// 跨页面共享的数据仓库（由 `MainTabView` 持有）。
///
/// SwiftUI `View` 切换后会重建，把账单、余额与设备台账提升到容器层缓存，
/// 页面切换时不重复请求，仅在下拉刷新时显式调用 `reload()`。
@MainActor
final class AppDataStore: ObservableObject {

    /// 完整账单（最近 3 个月），趋势图用
    @Published private(set) var bills: [BillDTO] = []
    @Published private(set) var balanceBills: [BillDTO] = []
    @Published private(set) var balanceBillsLoaded = false
    @Published private(set) var balanceRevision = UUID()
    @Published private(set) var loading = false
    /// 是否已经成功加载过一次。
    ///
    /// ⚠️ 有了它才能区分「还没加载」和「加载完是空的」——
    /// 账单真的为空时不能一直转圈，也不能拿空数组去算出一个假的余额。
    @Published private(set) var loaded = false
    @Published private(set) var billsError: String?

    /// 台账缓存（snCode → DeviceInfo）。
    /// 放在容器层避免页面重建后设备名短暂闪回蓝牙广播名（`KLCXKJ-Water`）。
    @Published private(set) var deviceInfos: [String: DeviceInfo] = [:]
    @Published private(set) var deviceLookupMessages: [String: String] = [:]
    /// 正在查询的 snCode，避免同一台设备并发重复请求
    private var resolving: Set<String> = []
    private var retryAfter: [String: Date] = [:]
    @Published private(set) var accountInfo: AccountInfo?
    @Published private(set) var projectName = ""
    @Published private(set) var profileLoaded = false
    @Published private(set) var profileError: String?
    private var profileTask: Task<Void, Never>?
    private var billsTask: Task<Void, Never>?
    /// 前一次账单请求在跑时收到了「结算完成，需要补刷」的信号
    private var needsFollowUpBills = false
    private var profileRefreshed = false
    private var billsRefreshed = false
    var onBillsLoaded: (([BillDTO]) -> Void)?
    private var generation = Session.shared.requestGeneration
    private var requestsCancelled = false
    private var sessionIsCurrent: Bool {
        !requestsCancelled && SessionWork.isCurrent(generation) && currentProfileOwner() == profileOwner
    }
    private var profileOwner: String
    private let currentProfileOwner: () -> String

    func isDefaultBill(_ bill: BillDTO) -> Bool {
        (bill.sourceProjectId == nil && bill.sourceAccountId == nil) ||
            (bill.sourceProjectId == Session.shared.projectId && bill.sourceAccountId == Session.shared.accountId)
    }

    init(profileOwnerProvider: @escaping () -> String = {
        let session = Session.shared
        return session.isLoggedIn ? session.projectId + ":" + session.accountId : ""
    }) {
        currentProfileOwner = profileOwnerProvider
        profileOwner = profileOwnerProvider()
        if let cached = BillHistoryCache.read(owner: profileOwner) {
            bills = cached
            refreshChargeRate(cached)
            balanceBills = cached
            balanceBillsLoaded = true
            loaded = true
        }
        if let cached = ProfileCache.read(owner: profileOwner) {
            accountInfo = cached.info
            projectName = cached.projectName
            profileLoaded = true
        }
    }

    /// 登录或重新登录后重置会话代数与归属，避免沿用旧实例的 generation / requestsCancelled 导致请求全部被拦截。
    func resetForCurrentSession() {
        billsTask?.cancel()
        profileTask?.cancel()
        billsTask = nil
        profileTask = nil
        requestsCancelled = false
        generation = Session.shared.requestGeneration
        profileOwner = currentProfileOwner()
        needsFollowUpBills = false
        profileRefreshed = false
        billsRefreshed = false
        loading = false
        billsError = nil
        profileError = nil
        deviceInfos = [:]
        deviceLookupMessages = [:]
        resolving.removeAll()
        retryAfter.removeAll()

        if !profileOwner.isEmpty, let cached = BillHistoryCache.read(owner: profileOwner) {
            bills = cached
            refreshChargeRate(cached)
            balanceBills = cached
            balanceBillsLoaded = true
            loaded = true
        } else {
            bills = []
            balanceBills = []
            balanceBillsLoaded = false
            loaded = false
        }
        if !profileOwner.isEmpty, let cached = ProfileCache.read(owner: profileOwner) {
            accountInfo = cached.info
            projectName = cached.projectName
            profileLoaded = true
        } else {
            accountInfo = nil
            projectName = ""
            profileLoaded = false
        }
        balanceRevision = UUID()
    }

    func loadProfileIfNeeded() async {
        guard sessionIsCurrent, !profileRefreshed, !profileOwner.isEmpty else { return }
        if let profileTask { await profileTask.value; return }
        let task = Task { @MainActor in
            defer { self.profileTask = nil }
            self.profileError = nil
            async let account = BillService.loadAccountInfo()
            async let project = BillService.loadProjectInfo()
            let (accountResult, projectResult) = await (account, project)
            guard self.sessionIsCurrent else { return }
            var merged = accountResult ?? self.accountInfo ?? .empty
            var identitySourceLoaded = accountResult != nil
            if merged.needsIdentity, let bound = await BillService.loadBindCardInfo() {
                identitySourceLoaded = true
                merged.fillIdentity(name: bound.name, studentId: bound.idCardNumber)
            }
            guard self.sessionIsCurrent else { return }
            if merged.needsIdentity, let campus = await BillService.loadCampusInfo() {
                identitySourceLoaded = true
                merged.fillIdentity(name: campus.studentName, studentId: campus.studentNumber)
            }
            guard self.sessionIsCurrent else { return }
            // 新响应缺字段不抹掉已知资料；有效的新账号响应优先于旧缓存。
            merged.fillIdentity(name: self.accountInfo?.name, studentId: self.accountInfo?.idCardNumber)
            self.accountInfo = merged
            if let name = projectResult?.projectName, !name.isEmpty { self.projectName = name }
            self.profileRefreshed = identitySourceLoaded && projectResult != nil
            self.profileLoaded = self.profileLoaded || identitySourceLoaded || projectResult != nil
            if self.profileLoaded {
                ProfileCache.save(owner: self.profileOwner, info: merged, projectName: self.projectName)
            }
            if !self.profileRefreshed { self.profileError = "获取个人信息失败，请重试" }
        }
        profileTask = task
        await task.value
    }

    func loadIfNeeded(refreshBalances: Bool = true) async {
        guard !billsRefreshed else { return }
        await reload(refreshBalances: refreshBalances)
    }

    /// 只刷新余额、不拉账单；供「打开时静默刷新 · 趣智校园余额」使用
    func refreshBalanceSilently() async {
        guard Prefs.silentRefreshBalance, sessionIsCurrent else { return }
        await BillService.refreshBalances()
        guard sessionIsCurrent else { return }
        balanceRevision = UUID()
    }

    /// 查台账（每轮扫描每台设备只查一次）。
    /// 蓝牙扫描回调约每 200ms 触发一次，不做收敛会对同一台查不到的设备疯狂重查。
    ///
    /// 直接写入一份台账结果（扫码绑定等已拿到 DeviceInfo 的场景）
    func putDeviceInfo(_ info: DeviceInfo, sn: String) {
        guard sessionIsCurrent else { return }
        deviceLookupMessages[sn] = nil
        deviceInfos[sn] = info
        if let ledgerSN = info.snCode, !ledgerSN.isEmpty { deviceInfos[ledgerSN] = info }
    }

    func deviceInfo(_ sn: String) async {
        guard sessionIsCurrent, !sn.isEmpty else { return }
        if deviceInfos[sn] != nil { return }
        if resolving.contains(sn) { return }
        if let retry = retryAfter[sn], retry > Date() { return }
        resolving.insert(sn)
        defer { resolving.remove(sn) }

        do {
            let info = try await DeviceLookup.load(sn)
            guard sessionIsCurrent else { return }
            if let info {
                putDeviceInfo(info, sn: sn)
            } else {
                deviceLookupMessages[sn] = "未查询到该设备，请检查设备码"
                retryAfter[sn] = Date().addingTimeInterval(60)
                AppLog.shared.w("台账查不到 \(sn)（success=true 但 data 为空）")
            }
        } catch {
            guard sessionIsCurrent else { return }
            let message = LoginFeedback.message(error)
            deviceLookupMessages[sn] = message.contains("网络") ? message : "获取设备信息失败，请稍后重试"
            if case let ApiError.business(_, reason) = error { deviceLookupMessages[sn] = LoginFeedback.chineseMessage(reason) }
            retryAfter[sn] = Date().addingTimeInterval(10)
            AppLog.shared.w("台账请求失败 \(sn)：\(error.localizedDescription)")
        }
    }

    /// 显式刷新（下拉 / 结算完成后刷新账单）
    ///
    /// - Parameter afterCurrent: 结算刚发生时的调用。如果此刻已经有一次账单请求在跑，
    ///   那一次的结果里**还没有这笔新账单**，直接 `await` 它等于白等 ——
    ///   所以标一个「跑完再补一轮」，等前一次结束后拉一次完整的。
    func reload(afterCurrent: Bool = false, refreshBalances: Bool = true) async {
        guard sessionIsCurrent else { return }
        if let billsTask {
            if afterCurrent { needsFollowUpBills = true }
            await billsTask.value
            return
        }
        loading = true
        let task = Task { @MainActor in
            defer {
                self.needsFollowUpBills = false
                self.loading = false
                self.billsTask = nil
            }
            while self.sessionIsCurrent, !Task.isCancelled {
                self.needsFollowUpBills = false
                await self.refreshBills(refreshBalances: refreshBalances)
                guard self.needsFollowUpBills else { break }
            }
        }
        billsTask = task
        await task.value
    }

    private func refreshBills(refreshBalances: Bool) async {
        billsError = nil
        if refreshBalances {
            await BillService.refreshBalances()
        }
        guard sessionIsCurrent else { return }
        // 余额返回后立刻通知界面重绘，无需等待后续 3 个月账单全部拉完
        balanceRevision = UUID()
        do {
            let result = try await BillService.loadMergedHistory(legacyDefault: balanceBillsLoaded ? balanceBills : nil)
            try Task.checkCancellation()
            guard sessionIsCurrent else { return }
            bills = result.bills
            refreshChargeRate(result.bills)
            balanceBills = result.defaultBills
            loaded = result.hasDefault || !result.bills.isEmpty
            balanceBillsLoaded = result.hasDefault
            billsRefreshed = !result.hadFailure
            if result.hasDefault { BillHistoryCache.save(result.defaultBills, owner: profileOwner) }
            if result.hadFailure {
                billsError = bills.isEmpty ? "获取账单失败，请重试" : "部分账单暂未更新，点此重试"
            }
            onBillsLoaded?(result.fresh)
        } catch {
            guard sessionIsCurrent else { return }
            billsError = "获取账单失败，请重试"
            AppLog.shared.w("账单刷新失败，保留已有数据：\(error.localizedDescription)")
        }
    }

    func cancelRequests() {
        // 会话取消后，旧实例不允许再发请求或接收回调
        requestsCancelled = true
        billsTask?.cancel()
        profileTask?.cancel()
    }

    /// 系统页面遮盖不等于退出；只在原登录已失效时销毁共享缓存任务。
    func cancelRequestsIfSessionEnded() {
        if !sessionIsCurrent { cancelRequests() }
    }

    // MARK: - 预估扣费

    /// 账单变化后重算费率并落盘 —— 灵动岛与淋浴页读的是 Prefs 里的值
    private func refreshChargeRate(_ list: [BillDTO]) {
        let rate = ChargeEstimator.estimate(bills: list)
        Prefs.chargeRatePerSecond = rate?.perSecond ?? 0
    }
}
