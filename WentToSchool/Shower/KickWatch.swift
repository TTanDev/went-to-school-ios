import Foundation

/// 主动挤号检测心跳。
///
/// 同一账号在别处登录后，旧会话 `loginCode` 会立即作废。每 25 秒探测一次 `/account/wallet`：
/// - 成功：顺手刷新钱包余额，洗完澡无需手动下拉即可看到最新余额
/// - 失败：仅 401/403 或明确失效文案才判定挤号，网络抖动/超时绝不把用户踢下线
///
/// 生命周期跟随主界面（`MainTabView`），退回登录页即停止。
@MainActor
final class KickWatch: ObservableObject {

    /// 心跳间隔（秒）
    static let intervalSec: UInt64 = 25

    private var task: Task<Void, Never>?

    /// 服务端表示「登录失效」的文案关键词（服务端无独立 errorCode，只能靠文案兜底）
    private static let kickKeywords = [
        "登录", "token", "失效", "过期", "认证", "未登录", "请重新",
    ]

    func start() {
        guard task == nil else { return }
        AppLog.shared.i("挤号检测启动（每 \(Self.intervalSec)s）")
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.intervalSec * 1_000_000_000)
                guard !Task.isCancelled else { return }
                guard let self else { return }
                await self.tick()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// 回到前台时立即探测一次（不再干等 25 秒）
    func probeNow() async {
        await tick()
    }

    private func tick() async {
        // 已经登出了（正常退出或被挤）就不用再问了
        guard Session.shared.isLoggedIn, Session.shared.kickedReason == nil else { return }

        let generation = Session.shared.requestGeneration
        let probe = await BillService.probeWallet()
        guard !Task.isCancelled, generation == Session.shared.requestGeneration else { return }

        if probe.ok {
            // 顺手刷新钱包余额
            if let v = probe.wallet?.moneyYuan {
                Prefs.walletBalance = String(v)
            }
            return
        }

        if probe.code == 401 || probe.code == 403 {
            Session.shared.kickOut(reason: probe.message ?? "登录已失效，请重新登录")
            return
        }

        // 网络异常/超时不算挤号，只认 401/403 与明确失效文案
        guard let message = probe.message, !message.isEmpty else { return }
        for keyword in Self.kickKeywords where message.contains(keyword) {
            Session.shared.kickOut(reason: message)
            return
        }
    }
}
