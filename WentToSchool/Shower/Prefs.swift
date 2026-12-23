import Foundation

/// 本地非敏感偏好存储（UserDefaults）。
///
/// 登录凭证（loginCode / 手机号）一律走 `Session` 的 Keychain，绝不落明文 UserDefaults。
enum Prefs {
    private static var d: UserDefaults { .standard }

    /// 预估扣费费率（元/秒），由最近 30 天账单算出。0 = 暂无样本
    static var chargeRatePerSecond: Double {
        get { d.double(forKey: "chargeRatePerSecond") }
        set { d.set(newValue, forKey: "chargeRatePerSecond") }
    }

    // MARK: - 上次使用的设备

    static var lastDeviceName: String {
        get { d.string(forKey: "lastDeviceName") ?? "" }
        set { d.set(newValue, forKey: "lastDeviceName") }
    }
    static var lastDeviceMac: String {
        get { d.string(forKey: "lastDeviceMac") ?? "" }
        set { d.set(newValue, forKey: "lastDeviceMac") }
    }
    static var lastDeviceSnCode: String {
        get { d.string(forKey: "lastDeviceSnCode") ?? "" }
        set { d.set(newValue, forKey: "lastDeviceSnCode") }
    }
    static var lastDeviceEmoji: String {
        get { d.string(forKey: "lastDeviceEmoji") ?? "🚿" }
        set { d.set(newValue, forKey: "lastDeviceEmoji") }
    }
    /// 设备**原始名**（未过 `formatDeviceName`）。
    ///
    /// 寝室筛选的 key 是从原始名「掐头去尾」得到的，拿显示名去比永远对不上
    /// （显示名被剥掉了楼层／把结尾的「洗手台」换成了「房」）。
    static var lastDeviceRawName: String {
        get { d.string(forKey: "lastDeviceRawName") ?? "" }
        set { d.set(newValue, forKey: "lastDeviceRawName") }
    }
    /// 设备类型说明（「卫生间热水器」这类），卡片副标题用
    static var lastDeviceTypeName: String {
        get { d.string(forKey: "lastDeviceTypeName") ?? "" }
        set { d.set(newValue, forKey: "lastDeviceTypeName") }
    }
    /// 预扣金额（元）。小组件／恢复订单拿不到 DeviceInfo 时靠它显示「预扣」
    static var lastDeviceWithholdMoney: Double {
        get { d.double(forKey: "lastDeviceWithholdMoney") }
        set { d.set(newValue, forKey: "lastDeviceWithholdMoney") }
    }
    /// 上次使用设备所属的**项目/账户** —— 合并多项目账单后，开关水要回到设备自己的项目
    static var lastDeviceProjectId: String {
        get { d.string(forKey: "lastDeviceProjectId") ?? "" }
        set { d.set(newValue, forKey: "lastDeviceProjectId") }
    }
    static var lastDeviceProjectAccountId: String {
        get { d.string(forKey: "lastDeviceProjectAccountId") ?? "" }
        set { d.set(newValue, forKey: "lastDeviceProjectAccountId") }
    }

    // MARK: - 寝室筛选

    static var boundRoom: String {
        get { d.string(forKey: "boundRoom") ?? "" }
        set { d.set(newValue, forKey: "boundRoom") }
    }

    // MARK: - 余额

    /// 一卡通余额（`/settlement/campus/userInfo` 的 `amount`，字符串原样存）
    static var campusBalance: String {
        get { d.string(forKey: "campusBalance") ?? "" }
        set { d.set(newValue, forKey: "campusBalance") }
    }
    /// 趣智校园钱包余额（`/account/wallet` 的 `accountRealMoney`）
    static var walletBalance: String {
        get { d.string(forKey: "walletBalance") ?? "" }
        set { d.set(newValue, forKey: "walletBalance") }
    }
    /// 手填的初始余额（拿不到任何真实余额时才用）
    static var manualBalance: String {
        get { d.string(forKey: "manualBalance") ?? "" }
        set { d.set(newValue, forKey: "manualBalance") }
    }
    static var manualBalanceTime: Double {
        get { d.double(forKey: "manualBalanceTime") }
        set { d.set(newValue, forKey: "manualBalanceTime") }
    }

    // MARK: - 用户确认过「需要蓝牙」的设备

    /// 306 之后用户选了「蓝牙开启」的设备。
    ///
    /// 下次再开这台就**直接走蓝牙**，不再白试一次云端、再吃一句 306。
    /// 存的是 snCode。
    static var bleDevices: Set<String> {
        get { Set(d.stringArray(forKey: "bleDevices") ?? []) }
        set { d.set(Array(newValue), forKey: "bleDevices") }
    }

    static func isBleDevice(_ sn: String) -> Bool {
        guard !sn.isEmpty else { return false }
        return bleDevices.contains(sn)
    }

    static func markBleDevice(_ sn: String) {
        guard !sn.isEmpty else { return }
        var s = bleDevices
        s.insert(sn)
        bleDevices = s
    }

    static func unmarkBleDevice(_ sn: String) {
        var s = bleDevices
        s.remove(sn)
        bleDevices = s
    }

    // MARK: - 设置项

    /// 通知总开关。分项偏好（使用中/结束/自动关停/响铃）已在 3.2.0 取消：
    /// 通知只做「状态提示」，不再让用户逐项开关；升级时由
    /// `NotificationPolicy.removeLegacyPreferences()` 清掉旧键。
    static var notifyEnabled: Bool {
        get { d.object(forKey: "notifyEnabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "notifyEnabled") }
    }
    /// 实时活动（灵动岛）开关，默认开启
    static var liveActivityEnabled: Bool {
        get { d.object(forKey: "liveActivityEnabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "liveActivityEnabled") }
    }

    static var trendEnabled: Bool {
        get { d.object(forKey: "trendEnabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "trendEnabled") }
    }
    /// 「显示学生等级卡」开关，默认开启
    static var showStudentLevelCard: Bool {
        get { d.object(forKey: "showStudentLevelCard") as? Bool ?? true }
        set { d.set(newValue, forKey: "showStudentLevelCard") }
    }
    /// 「打开时静默刷新 · 趣智校园余额」开关，默认开启
    static var silentRefreshBalance: Bool {
        get { d.object(forKey: "silentRefreshBalance") as? Bool ?? true }
        set { d.set(newValue, forKey: "silentRefreshBalance") }
    }
    /// `LAST_7_DAYS` / `THIS_MONTH`
    static var trendRange: String {
        get { d.string(forKey: "trendRange") ?? "LAST_7_DAYS" }
        set { d.set(newValue, forKey: "trendRange") }
    }
    /// `BAR` / `LINE`
    static var trendChartType: String {
        get { d.string(forKey: "trendChartType") ?? "LINE" }
        set { d.set(newValue, forKey: "trendChartType") }
    }
    static var trendCollapsed: Bool {
        get { d.object(forKey: "trendCollapsed") as? Bool ?? true }
        set { d.set(newValue, forKey: "trendCollapsed") }
    }

    // MARK: - 上次消费

    static var lastConsumeYuan: Double {
        get { d.double(forKey: "lastConsumeYuan") }
        set { d.set(newValue, forKey: "lastConsumeYuan") }
    }

    /// 某台设备的上次消费金额，0 表示暂无记录。
    /// 按 snCode 独立存储，避免切换设备后把上一台的消费金额套到新设备上。
    static func lastConsumeFor(_ snCode: String) -> Double {
        guard !snCode.isEmpty else { return 0 }
        return d.double(forKey: "consume_\(snCode)")
    }

    /// 记一笔消费。金额为 0 时不动已有记录，避免「本次无消费」把历史值抹掉。
    static func consumeRecordedAt(_ snCode: String) -> Double { d.double(forKey: "consume_time_\(snCode)") }
    static func recordConsume(_ snCode: String, amount: Double, atMs: Double = Date().timeIntervalSince1970 * 1000) {
        // 金额和消费时刻都要可信：乱序/补发的旧结算不能把「上次消费」改早
        guard amount.isFinite, amount > 0, !snCode.isEmpty,
              atMs.isFinite, atMs > 0, atMs >= consumeRecordedAt(snCode) else { return }
        d.set(amount, forKey: "consume_\(snCode)")
        d.set(atMs, forKey: "consume_time_\(snCode)")
        d.set(Date().timeIntervalSince1970 * 1000, forKey: "lastConsumeTime")
    }

    // MARK: - 每台设备的计时 / 自动关停
    // 落盘保存，确保 App 被杀或切后台重开后计时与倒计时仍能续上。

    static func startedAt(_ snCode: String) -> Int64 {
        guard !snCode.isEmpty else { return 0 }
        return Int64(d.double(forKey: "startedAt_\(snCode)"))
    }

    static func setStartedAt(_ snCode: String, _ ms: Int64) {
        guard !snCode.isEmpty else { return }
        d.set(Double(ms), forKey: "startedAt_\(snCode)")
    }

    /// 自动关停剩余秒数。—— 存的是**截止时间戳**，按当前时间算，不会因计时器延迟走偏
    static func autoDisconRemain(_ snCode: String) -> Int {
        guard !snCode.isEmpty else { return 0 }
        let deadline = d.double(forKey: "autoDiscon_\(snCode)")
        return AutoCloseDeadline.remainingSeconds(deadlineMs: deadline, nowMs: Date().timeIntervalSince1970 * 1000)
    }

    static func isAutoDisconDue(_ snCode: String) -> Bool {
        guard !snCode.isEmpty else { return false }
        let deadline = d.double(forKey: "autoDiscon_\(snCode)")
        return AutoCloseDeadline.isDue(deadlineMs: deadline, nowMs: Date().timeIntervalSince1970 * 1000)
    }

    static func setAutoDisconRemain(_ snCode: String, seconds: Int) {
        guard !snCode.isEmpty else { return }
        if seconds <= 0 {
            d.removeObject(forKey: "autoDiscon_\(snCode)")
        } else {
            d.set(Date().timeIntervalSince1970 * 1000 + Double(seconds) * 1000,
                  forKey: "autoDiscon_\(snCode)")
        }
    }

    static func clearAutoDiscon(_ snCode: String) {
        guard !snCode.isEmpty else { return }
        d.removeObject(forKey: "autoDiscon_\(snCode)")
    }

    // MARK: - 蓝牙会话

    /// 蓝牙会话（JSON 字符串），单独落盘。
    /// 结算与补结算依赖开阀时从设备读出的 protocolType / randomNumber，进程重启后需从这里回读。
    static var bleSessionJson: String {
        get { d.string(forKey: "bleSessionJson") ?? "" }
        set { d.set(newValue, forKey: "bleSessionJson") }
    }

    // MARK: - 通知按钮触发的待处理动作
    // 后台通知回调无法直接操作蓝牙或保证网络，因此记录目标动作，回到前台由界面执行。

    // 动作改由 AppNotifications 持有带设备/订单身份的队列；不再保存无目标的布尔标记。

    // MARK: - 退出登录清理

    /// 清理账号相关的本地偏好。
    ///
    /// - 保留手填的初始余额（先备份再写回），避免换号后重复填写
    /// - 被挤号时可保留订单恢复所需键（`activeOrders` / `lastDevice*` / `startedAt_*` / `autoDiscon_*`），
    ///   确保重登后仍能停止正在出水的设备；正常退出时一并清空。
    static func clear(preserveActiveRecovery: Bool = false) {
        let keepBalance = manualBalance
        let keepBalanceTime = manualBalanceTime

        for key in [
            "boundRoom",
            "lastConsumeMoney", "lastConsumeTime",
            "campusBalance", "walletBalance", "schoolName",
            "pendingSettlements",
            "pendingStopRequest", "pendingOpenShower",
            // 设备级知识，但和账号绑定过（用户确认过「这台要蓝牙」），换号不适用
            "bleDevices",
        ] {
            d.removeObject(forKey: key)
        }

        // 动态前缀：账单缓存 / 每设备消费
        for key in d.dictionaryRepresentation().keys {
            if key.hasPrefix("consume_") || key.hasPrefix("billCache_") {
                d.removeObject(forKey: key)
            }
        }

        if !preserveActiveRecovery {
            ActiveOrderStore.clear()
            for key in d.dictionaryRepresentation().keys where
                key == "activeOrders" || key.hasPrefix("lastDevice") ||
                key.hasPrefix("startedAt_") || key.hasPrefix("autoDiscon_") {
                d.removeObject(forKey: key)
            }
        }

        // 手填余额原样写回
        manualBalance = keepBalance
        manualBalanceTime = keepBalanceTime

        AppLog.shared.i("已清理账号本地数据（保留恢复态：\(preserveActiveRecovery)）")
    }
}

/// 账户余额估算与来源选择。
///
/// 按优先级取首个可用来源：
/// 1. 一卡通（`GET /settlement/campus/userInfo`，校园卡免密支付学校）
/// 2. 趣智校园钱包（`GET /account/wallet`）
/// 3. 本地估算（前两者都不可用时的兜底）
///
/// 界面标题需跟随来源变化，避免钱包余额被误认为一卡通余额。
enum BalanceEstimator {

    static var campusYuan: Double? {
        let s = Prefs.campusBalance
        return s.isEmpty ? nil : Double(s)
    }

    static var walletYuan: Double? {
        let s = Prefs.walletBalance
        return s.isEmpty ? nil : Double(s)
    }

    static var realBalance: Double? { campusYuan ?? walletYuan }

    static var hasRealBalance: Bool { realBalance != nil }
    static var hasCampusBalance: Bool { campusYuan != nil }
    static var hasWalletBalance: Bool { walletYuan != nil }

    /// 余额标题 —— 按**钱在哪**写
    static var title: String {
        if hasCampusBalance { return "一卡通余额" }
        if hasWalletBalance { return "趣智校园余额" }
        return "余额"
    }

    /// 余额来源说明（卡片底部那行小字）
    static var sourceText: String {
        if hasCampusBalance { return "来自校园卡账户的实时余额" }
        if hasWalletBalance { return "来自趣智校园账户的实时余额" }
        return "仅通过初始金额和账单进行估算，并非真实余额"
    }

    /// 账单里的日期 → 毫秒时间戳；解析不了返回 0（会被当成「早于填余额的时刻」）
    static func billTimeMs(_ consumeDate: String) -> Double {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let d = f.date(from: consumeDate) { return d.timeIntervalSince1970 * 1000 }
        // 有的账单只到分钟
        f.dateFormat = "yyyy-MM-dd HH:mm"
        if let d = f.date(from: consumeDate) { return d.timeIntervalSince1970 * 1000 }
        return 0
    }

    /// 有真实余额就直接用它；否则 = 手填初始余额 − 填完之后产生的消费
    static func estimate(_ bills: [BillDTO]) -> Double {
        if let real = realBalance { return real }
        let initial = Prefs.manualBalance
        guard !initial.isEmpty, let base = Double(initial) else { return 0 }
        let since = Prefs.manualBalanceTime
        let spent = bills
            .filter { billTimeMs($0.consumeDate ?? "") > since }
            .reduce(0.0) { $0 + ($1.yuan ?? 0) }
        return base - spent
    }

    /// 没填过初始余额、也拿不到真实余额时显示「—」，免得被当成余额为 0
    static func format(_ balance: Double) -> String {
        if !hasRealBalance && Prefs.manualBalance.isEmpty { return "¥ —" }
        return "¥ \(MoneyFormat.format(balance))"
    }
}
