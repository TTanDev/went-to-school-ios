import Foundation

/// 活跃订单的持久化记录。
///
/// 保存设备、订单、预扣、控制通道和项目账户（旧记录按台账重新校验）。
/// `protocolType` / `randomNumber` / `consumeDate` 等蓝牙会话参数不放这里，
/// 另存 `Prefs.bleSessionJson`，避免把高频变动的会话态和订单索引揉成一团。
struct ActiveOrderRecord: Codable, Equatable {
    var snCode: String
    var orderNo: String
    var deviceName: String
    var deviceMac: String
    var deviceEmoji: String
    var preDeduct: Double
    /// 新记录显式保存控制通道；旧记录缺字段时保持未知，由设备台账确认。
    var isBluetooth: Bool? = nil
    var projectId: String? = nil
    var projectAccountId: String? = nil
    var authOwner: String? = nil
}

/// 活跃订单仓库。
///
/// 界面、结算任务与启动恢复会并发读写，用锁把「读-改-写」串行化，
/// 只暴露 `upsert` / `replace` / `remove`，防止后写覆盖导致订单凭空消失或复活。
///
/// ⚠️ 这份数据是「有没有正在用水」的唯一事实来源：
/// - 首页「使用中的设备」卡片
/// - 启动时的订单恢复
/// - 退出登录的守卫
///
/// 三处都读它，所以只能有一个写入入口。
enum ActiveOrderStore {

    private static let key = "activeOrders"
    private static let finishedKey = "finishedOrderIdentities"
    private struct FinishedOrder: Codable {
        let snCode: String
        let orderNo: String
    }
    /// 递归锁：`record` 之类的方法内部会再调 `all()` / `save()`，普通锁会自锁死
    private static let lock = NSRecursiveLock()

    static func all() -> [ActiveOrderRecord] {
        lock.lock(); defer { lock.unlock() }
        return load()
    }

    static func find(_ snCode: String) -> ActiveOrderRecord? {
        guard !snCode.isEmpty else { return nil }
        return all().first { $0.snCode == snCode }
    }

    static func isRunning(_ snCode: String) -> Bool {
        guard !snCode.isEmpty else { return false }
        return all().contains { $0.snCode == snCode }
    }

    /// 原子地修改整份列表
    static func update(_ block: (inout [ActiveOrderRecord]) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var list = load()
        block(&list)
        save(list)
    }

    /// 加入；已存在同 snCode 的直接替换，不产生重复
    static func upsert(_ order: ActiveOrderRecord) {
        update { list in
            if let i = list.firstIndex(where: { $0.snCode == order.snCode }) {
                list[i] = order
            } else {
                list.append(order)
            }
        }
    }

    /// 就地替换同 snCode 的那条（不存在则忽略 —— 不要凭空创建）
    static func replace(_ order: ActiveOrderRecord) {
        update { list in
            if let i = list.firstIndex(where: { $0.snCode == order.snCode }) {
                list[i] = order
            }
        }
    }

    /// 只补 orderNo。
    ///
    /// ⚠️ 单独一个方法而不是「读出来改再 upsert」：`upsert` 会整条覆盖，
    /// 并发时可能把别的路径刚写进去的字段冲掉。
    static func updateOrderNo(snCode: String, orderNo: String) {
        guard !snCode.isEmpty, !orderNo.isEmpty else { return }
        update { list in
            if let i = list.firstIndex(where: { $0.snCode == snCode }) {
                list[i].orderNo = orderNo
            }
        }
    }

    static func remove(_ snCode: String) {
        guard !snCode.isEmpty else { return }
        update { $0.removeAll { $0.snCode == snCode } }
    }

    /// 已确认关闭与普通删除不同：保留结束身份，拒绝服务端短暂返回的旧订单。
    /// 与活跃记录用同一把锁，避免「刚移除又被查询加回」；退出账号时一起清理。
    static func finish(_ snCode: String) {
        lock.lock(); defer { lock.unlock() }
        if let record = find(snCode) {
            var finished = loadFinished()
            finished.removeAll { $0.snCode == snCode && $0.orderNo == record.orderNo }
            finished.append(FinishedOrder(snCode: snCode, orderNo: record.orderNo))
            if let data = try? JSONEncoder().encode(Array(finished.suffix(128))) {
                UserDefaults.standard.set(data, forKey: finishedKey)
            }
        }
        remove(snCode)
    }

    static func wasFinished(snCode: String, orderNo: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return loadFinished().contains {
            $0.snCode == snCode && ($0.orderNo == orderNo || $0.orderNo.isEmpty || orderNo.isEmpty)
        }
    }

    /// 确认空闲后，未知订单号的临时拦截可以解除；已知订单号继续去重。
    static func confirmIdle(_ snCode: String) {
        lock.lock(); defer { lock.unlock() }
        let finished = loadFinished().filter { $0.snCode != snCode || !$0.orderNo.isEmpty }
        if let data = try? JSONEncoder().encode(finished) {
            UserDefaults.standard.set(data, forKey: finishedKey)
        }
    }

    private static func loadFinished() -> [FinishedOrder] {
        guard let data = UserDefaults.standard.data(forKey: finishedKey) else { return [] }
        return (try? JSONDecoder().decode([FinishedOrder].self, from: data)) ?? []
    }

    static func clear() {
        lock.lock(); defer { lock.unlock() }
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: finishedKey)
    }

    // MARK: - 内部

    private static func load() -> [ActiveOrderRecord] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([ActiveOrderRecord].self, from: data)) ?? []
    }

    private static func save(_ list: [ActiveOrderRecord]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
