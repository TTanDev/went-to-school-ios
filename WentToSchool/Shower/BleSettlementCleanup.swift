import Foundation

/// 记账与设备清理是两个结果；清理失败不能把已记账订单上报作废。
struct BleSettlementResult {
    let uploadAccepted: Bool
    let recordCleared: Bool
    let amount: Double?
    static let failed = BleSettlementResult(uploadAccepted: false, recordCleared: false, amount: nil)
}

enum BleSettlementCleanup {
    /// 硬件已处于 state=3/6（已停水待结算）时，判断本机活跃订单是否允许直接补结算：
    /// 蓝牙通道在部分项目不返回 orderNo，且云端 queryUsing 对蓝牙表恒返回空，
    /// 仅当服务端明确返回不同的非空订单号时才拦截。
    static func canSettlePendingOrder(localOrderNo: String, serverOrderNo: String) -> Bool {
        localOrderNo.isEmpty || serverOrderNo.isEmpty || localOrderNo == serverOrderNo
    }

    /// 等设备从关阀过渡态落稳：无应答重试，state==1（阀门仍在转）时继续轮询。
    @MainActor
    static func waitForSettleState(
        isCurrent: () -> Bool,
        maxNullAttempts: Int = 3,
        maxValveClosePolls: Int = 4,
        delay: () async -> Void = { try? await Task.sleep(nanoseconds: 600_000_000) },
        query: () async -> DeviceState?
    ) async -> DeviceState? {
        var latest: DeviceState?
        let nullLimit = max(1, maxNullAttempts)
        for attempt in 0..<nullLimit {
            guard isCurrent(), !Task.isCancelled else { return nil }
            if let st = await query() {
                latest = st
                break
            }
            if attempt + 1 < nullLimit {
                await delay()
            }
        }
        guard var current = latest else { return nil }
        let closePolls = max(0, maxValveClosePolls)
        for _ in 0..<closePolls where current.state == 1 {
            await delay()
            guard isCurrent(), !Task.isCancelled else { return current }
            if let next = await query() {
                current = next
            }
        }
        return current
    }

    /// 写回 0x86 后回读状态确认记录已清；首次没清掉时再写一次。
    @MainActor
    static func confirm(
        isCurrent: () -> Bool,
        maxAttempts: Int = 2,
        retryDelay: () async -> Void = { try? await Task.sleep(nanoseconds: 400_000_000) },
        writeBack: () async -> Void,
        readState: () async -> Int?
    ) async -> Bool {
        let attempts = max(1, maxAttempts)
        for attempt in 0..<attempts {
            guard isCurrent(), !Task.isCancelled else { return false }
            await writeBack()
            guard isCurrent(), !Task.isCancelled else { return false }
            let state = await readState()
            guard isCurrent(), !Task.isCancelled else { return false }
            // 0x86 的 ACK 不能代替状态回读；未知、仍有遗留记录均不算已清理。
            if state == 0 { return true }
            if attempt + 1 < attempts {
                await retryDelay()
            }
        }
        return false
    }
}
