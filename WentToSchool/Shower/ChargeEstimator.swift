import Foundation

/// 预估扣费 —— 用历史账单反推「每秒 / 每分钟」的真实费用。
///
/// ## 规则（按需求定义）
///
/// - 样本窗口：**当天 + 前 29 天**（共 30 天）
/// - **剔除金额 0.03 的账单**：那是系统最低起扣额，跟实际用水量无关，
///   混进来会把单价严重拉低（不管有没有用水，最低都要先扣 0.03）
/// - 单笔时长 = `uploadDate`（结算上传时间）− `consumeDate`（开阀时间），
///   合法区间 15 秒 ~ **1 小时**。超过 1 小时的一律不计入 ——
///   淋浴不可能洗这么久，那种时长是「别人手机代上传」造成的：
///   宿舍热水器谁先连谁代传，别人先洗就会把后面几笔一起批量补传
///   （实测都卡在次日 18:50~19:05 或当天整点批次），
///   `uploadDate` 与真实关阀时间无关，算出来的时长是十几小时的假数据
/// - 每秒费用 = Σ金额 / Σ时长；样本不足（无有效账单 或 总时长 < 60s）时不出结果
/// - **近 7 天加权**：最近 7 天的样本权重 ×3。花洒开度、热水温度这几周在变，
///   30 天前的单价对「今晚要花多少钱」的参考价值明显低于昨天，
///   等权平均会把近期偏贵的读数往下拽（实测等权 0.141 元/分，近 7 天加权 0.152）
enum ChargeEstimator {

    /// 最低起扣金额，这类账单要剔除
    static let minimumCharge: Double = 0.03

    /// 统计窗口（天）：当天 + 前 29 天
    static let windowDays = 30

    /// 近期加权窗口（天）：今天 + 前 6 天
    static let recentDays = 7

    /// 近期样本权重倍数
    static let recentWeight: Double = 3

    struct Rate {
        /// 元/秒
        let perSecond: Double
        /// 元/分钟
        var perMinute: Double { perSecond * 60 }
        /// 参与计算的账单数
        let sampleCount: Int
        /// 其中落在近 7 天（权重 ×3）的笔数
        var recentCount: Int = 0
        /// 参与计算的总时长（秒，未加权）
        let sampleSeconds: Int
        /// 因偏离中位数过多被剔除的样本数
        var discarded: Int = 0
        /// 漏斗统计（用于回答「为什么样本这么少」）
        var funnel = Funnel()
    }

    /// 样本漏斗：窗口内每一类被排除的原因计数
    struct Funnel {
        /// 落在 30 天窗口内的账单总数
        var inWindow = 0
        /// 金额恰为 0.03（最低起扣）被剔除
        var minimumCharge = 0
        /// 金额无效（<= 0 或解析失败）
        var badAmount = 0
        /// 没有结束时间可用（未结算 uploadDate 为空，或时长 < 15 秒）
        var noDuration = 0
        /// 时长超过 1 小时 —— 基本是别人设备代上传的批量补录，不算错但没法用
        var batchUpload = 0
    }

    /// 逐笔样本全部走 `AppLog.v`（详细日志）：默认日志界面看不到，
    /// 但文件里完整保留，开发者模式打开「详细日志」就能核对每一笔。
    static func estimate(bills: [BillDTO], today: Date = Date()) -> Rate? {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        let todayStart = cal.startOfDay(for: today)
        guard let windowStart = cal.date(byAdding: .day, value: -(windowDays - 1), to: todayStart),
              let windowEnd = cal.date(byAdding: .day, value: 1, to: todayStart) else { return nil }

        // ① 收集候选样本（金额 + 时长 + 日期）
        var candidates: [(amount: Double, seconds: Int, day: Date)] = []
        var funnel = Funnel()
        for bill in bills {
            let ms = BalanceEstimator.billTimeMs(bill.consumeDate ?? "")
            guard ms > 0 else { continue }
            let at = Date(timeIntervalSince1970: ms / 1000)
            guard at >= windowStart, at < windowEnd else { continue }
            funnel.inWindow += 1

            guard let amount = bill.yuan, amount.isFinite, amount > 0 else {
                funnel.badAmount += 1
                continue
            }
            if abs(amount - minimumCharge) < 0.0005 {   // 最低起扣单
                funnel.minimumCharge += 1
                continue
            }
            guard let raw = bill.rawDurationSeconds else {
                funnel.noDuration += 1
                continue
            }
            guard let duration = bill.durationSeconds else {
                // raw ≥ 可选上限：极短（< 15 秒，多半是空转）或超 1 小时（代上传）
                if raw > 60 * 60 { funnel.batchUpload += 1 } else { funnel.noDuration += 1 }
                continue
            }
            candidates.append((amount, duration, at))
        }
        guard !candidates.isEmpty else { return nil }

        // ② 抗污染：先看每笔的单价，再把偏离中位数过远的样本剔掉。
        //
        // 为什么必须这么做：结束时间只能用 `uploadDate`（结算上传时刻），
        // 结算一旦延迟，时长就被拉长，单价会异常偏低（见过 1.83 元/2 小时这种），
        // 直接做 Σ金额/Σ时长 会被一两笔脏数据腰斩。中位数不受少数极端值影响。
        let perBill = candidates.map { $0.amount / Double($0.seconds) }
        let median = perBill.sorted()[perBill.count / 2]
        var kept: [(amount: Double, seconds: Int, day: Date)] = []
        for (index, rate) in perBill.enumerated() {
            let withinBand = rate >= median * 0.45 && rate <= median * 2.4
            if withinBand { kept.append(candidates[index]) }
        }
        let used = kept.isEmpty ? candidates : kept

        // ③ 加权平均：近 7 天样本 ×3，其余 ×1
        let totalWeight = used.reduce(0.0) { $0 + weight(for: $1.day, todayStart: todayStart, cal: cal) }
        let money = used.reduce(0.0) { $0 + $1.amount * weight(for: $1.day, todayStart: todayStart, cal: cal) }
        let seconds = used.reduce(0.0) { $0 + Double($1.seconds) * weight(for: $1.day, todayStart: todayStart, cal: cal) }
        guard seconds >= 60, totalWeight > 0 else { return nil }
        let perSecond = money / seconds
        guard perSecond.isFinite, perSecond > 0 else { return nil }
        let recentCount = used.filter { weight(for: $0.day, todayStart: todayStart, cal: cal) > 1 }.count
        return Rate(perSecond: perSecond,
                    sampleCount: used.count,
                    recentCount: recentCount,
                    sampleSeconds: used.reduce(0) { $0 + $1.seconds },
                    discarded: candidates.count - used.count,
                    funnel: funnel)
    }

    /// 样本权重：落在近 7 天（今天 + 前 6 天）的样本 ×3，其余 ×1
    private static func weight(for day: Date, todayStart: Date, cal: Calendar) -> Double {
        let start = cal.startOfDay(for: day)
        guard let days = cal.dateComponents([.day], from: start, to: todayStart).day else { return 1 }
        return (days >= 0 && days < recentDays) ? recentWeight : 1
    }

    private static func dayText(_ day: Date, cal: Calendar) -> String {
        let c = cal.dateComponents([.month, .day], from: day)
        return String(format: "%02d-%02d", c.month ?? 0, c.day ?? 0)
    }

    /// 正在洗澡这一单的预估费用（元）。
    ///
    /// 按 **5 秒步进**取整：与「每 5 秒刷新」的展示节奏一致，
    /// 也避免数字每秒钟都在跳。
    static func fee(elapsed: Int, rate: Double) -> Double {
        let bucketed = max(0, elapsed / 5 * 5)
        return rate * Double(bucketed)
    }

    /// 展示文案（如 `≈¥0.42`）
    static func text(elapsed: Int, rate: Double) -> String {
        String(format: "≈¥%.2f", fee(elapsed: elapsed, rate: rate))
    }
}
