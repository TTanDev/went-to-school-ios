import Foundation

/// 一条金额尚未落定的待对账记录。
///
/// 当结算查询返回未知（`nil`），或仅推断为零消费而账单列表尚无记录时登记；
/// 后续拉到账单列表时自动复核补齐金额，核不到则维持原判。
struct PendingSettlement: Codable, Equatable {
    var snCode: String
    var orderNo: String
    /// 开阀时间（毫秒时间戳）
    var startedAt: Int64
    var deviceName: String
    /// 登记时刻（毫秒时间戳）
    var createdAt: Int64
    /// 用水时长（秒），登记时就定下来。
    ///
    /// 事后对账补通知时已经拿不到准确的结束时刻了（服务早收工、界面也退了），
    /// 不存一份的话，补发的通知只能写「消费 ¥x.xx」而写不出用时。
    var elapsedSec: Int = 0
    var projectId: String? = nil
    var accountId: String? = nil
    var authOwner: String? = nil

    func isSameOrder(as other: Self) -> Bool {
        guard snCode == other.snCode, projectId == other.projectId,
              accountId == other.accountId, authOwner == other.authOwner else { return false }
        if startedAt > 0, other.startedAt > 0 {
            return startedAt == other.startedAt &&
                (orderNo.isEmpty || other.orderNo.isEmpty || orderNo == other.orderNo)
        }
        return !orderNo.isEmpty && orderNo == other.orderNo
    }

    var consumptionTime: Double { Double(startedAt > 0 ? startedAt : createdAt) }
}

struct SettlementUpdate: Equatable {
    let order: PendingSettlement
    let amount: Double
    var snCode: String { order.snCode }
}

struct SettlementReconciliation: Equatable {
    var updates: [SettlementUpdate] = []
    var remaining: [PendingSettlement] = []
}

/// 待对账记录的持久化读写。
enum PendingSettlementStore {

    private static let key = "pendingSettlements"
    private static let lock = NSRecursiveLock()

    static func all() -> [PendingSettlement] {
        lock.lock(); defer { lock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([PendingSettlement].self, from: data)) ?? []
    }

    static func save(_ items: [PendingSettlement]) {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(items) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// 同一设备的不同订单可以同时待对账。
    static func record(_ item: PendingSettlement) {
        lock.lock(); defer { lock.unlock() }
        var items = all().filter { !$0.isSameOrder(as: item) }
        items.append(item)
        save(items)
    }

    static func clear(_ item: PendingSettlement) {
        lock.lock(); defer { lock.unlock() }
        save(all().filter { !$0.isSameOrder(as: item) })
    }

    static func clearAll() {
        lock.lock(); defer { lock.unlock() }
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// 用账单列表复核待对账记录。
///
/// 两条匹配规则（按可信度排序）：
/// 1. `orderNo` 精确命中（优先）
/// 2. 设备名 + 时间窗（`orderNo` 为空时兜底，如部分蓝牙表）
///
/// 时间窗以开阀时刻为基准前后各留 3 分钟：服务端下单时间通常比本地开阀确认早 1~2 秒，
/// 窗口必须往前放宽。
enum SettlementReconciler {

    /// 超过 7 天的记录直接丢弃：订单早就结算完了，再对账只是白白多发一条通知
    static let maxAgeMs: Int64 = 7 * 24 * 60 * 60 * 1000
    static let timeSlackMs: Int64 = 3 * 60 * 1000

    static func match(
        _ bills: [BillDTO], orderNo: String, deviceName: String, from: Int64, until: Int64
    ) -> BillDTO? {
        let number = orderNo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !number.isEmpty {
            return bills.first { $0.orderNo == number } ?? bills.first { $0.orderId == number }
        }
        guard from > 0, !deviceName.isEmpty else { return nil }
        let candidates = bills.filter {
            let time = BalanceEstimator.billTimeMs($0.consumeDate ?? "")
            return $0.displayNamePart == deviceName && time >= Double(from) && time <= Double(until)
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    static func reconcile(
        pending: [PendingSettlement],
        bills: [BillDTO],
        defaultProject: ProjectAuthContext? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> SettlementReconciliation {
        var available = bills
        var updates: [SettlementUpdate] = []
        var remaining: [PendingSettlement] = []

        for item in pending {
            if nowMs - item.createdAt > maxAgeMs { continue }

            guard item.authOwner == nil || item.authOwner == defaultProject?.owner else {
                remaining.append(item)
                continue
            }
            let scope = available.filter { bill in
                if item.projectId != nil || item.accountId != nil {
                    return item.projectId != nil && item.accountId != nil &&
                        bill.sourceProjectId == item.projectId && bill.sourceAccountId == item.accountId
                }
                return (bill.sourceProjectId == nil && bill.sourceAccountId == nil) ||
                    (bill.sourceProjectId == defaultProject?.projectId && bill.sourceAccountId == defaultProject?.accountId)
            }
            let matched = match(scope, orderNo: item.orderNo, deviceName: item.deviceName,
                from: item.startedAt > 0 ? item.startedAt - timeSlackMs : 0,
                until: item.createdAt + timeSlackMs)

            guard let matched, let amount = matched.yuan, amount > 0 else {
                remaining.append(item)
                continue
            }

            if let i = available.firstIndex(where: { $0.id == matched.id }) {
                available.remove(at: i)
            }
            updates.append(SettlementUpdate(order: item, amount: amount))
        }

        return SettlementReconciliation(updates: updates, remaining: remaining)
    }
}
