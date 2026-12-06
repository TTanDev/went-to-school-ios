import SwiftUI

/// 账单页 —— 二开 v2：**完全原生化**（原生 List/insetGrouped）。
///
/// - 余额：Section 信息行（趣智校园余额），手动填写初始金额走原生 alert（含输入框）
/// - 消费趋势：List 内原生 DisclosureGroup 折叠，内部图表逻辑不变
/// - 账单：最近 20 次的 List 行，点按弹原生 sheet 详情
/// - 代扣：原生 alert 二次确认（动钱操作保留确认步骤）
/// - 功能与原版完全一致：余额估算、未支付代扣、下拉刷新、小组件打开账单
struct ShowerBillsView: View {
    @ObservedObject private var widgets = WidgetBridge.shared
    @Environment(\.appColors) private var colors

    /// 账单/余额由容器层持有（对照 Android 的 MainViewModel），
    /// 页面切走再切回来不会重新请求
    @ObservedObject var store: AppDataStore
    @ObservedObject var flow: ShowerFlow
    /// 未支付账单 + 代扣（对照 Android 的 MainViewModel 同名部分）
    @ObservedObject var deduct: DeductService

    @State private var detailBill: BillDTO?
    /// 待确认的代扣账单。这是动钱的操作，不弹确认框直接扣太莽了
    @State private var pendingDeduct: BillDTO?
    @State private var showEditDialog = false
    @State private var editValue = ""
    @State private var trendEnabled = Prefs.trendEnabled
    @State private var trendExpanded = !Prefs.trendCollapsed

    /// 列表只显示最近 20 次（对照 Android 的 `billList = all.take(20)`）
    private var recent: [BillDTO] { Array(store.bills.prefix(20)) }

    private var balanceTitle: String { "趣智校园余额" }
    private var selectedBalance: Double? { BalanceEstimator.walletYuan }
    private var canEstimate: Bool { !BalanceEstimator.hasRealBalance }
    private var estimate: Double? {
        guard canEstimate, store.balanceBillsLoaded, !Prefs.manualBalance.isEmpty else { return nil }
        return BalanceEstimator.estimate(store.balanceBills)
    }
    private var displayBalance: Double? { selectedBalance ?? estimate }
    private var balanceSource: String {
        if estimate != nil { return "仅通过初始金额和账单进行估算，并非真实余额" }
        return selectedBalance == nil ? "暂未获取到趣智校园余额" : "来自趣智校园账户的实时余额"
    }

    var body: some View {
        List {
            balanceSection
            if trendEnabled {
                trendSection
            }
            billsSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("消费账单")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await store.reload()
            await deduct.load()
        }
        .task { await load() }
        .task { await openWidgetBill() }
        .onChange(of: widgets.pendingBillID) { _ in Task { await openWidgetBill() } }
        .onAppear { trendEnabled = Prefs.trendEnabled }
        // 手动填写初始金额：原生 alert + 输入框
        .alert("手动填写余额", isPresented: $showEditDialog) {
            TextField("余额 (元)", text: $editValue)
                .keyboardType(.decimalPad)
            Button("取消", role: .cancel) {}
            Button("保存") {
                Prefs.manualBalance = editValue
                Prefs.manualBalanceTime = Date().timeIntervalSince1970 * 1000
            }
        } message: {
            Text("此操作仅用于本地估算，不会修改账户真实余额")
        }
        // 账单详情：原生抽屉（高度实测自适应，底部不空）
        .sheet(item: $detailBill) { dto in
            BillDetailSheet(dto: dto, onClose: { detailBill = nil })
        }
        // 代扣确认：原生 alert（动钱操作必须二次确认）
        .alert(
            "请求代扣",
            isPresented: Binding(
                get: { pendingDeduct != nil },
                set: { if !$0 { pendingDeduct = nil } }
            )
        ) {
            Button("取消", role: .cancel) {}
            Button("请求代扣", role: .destructive) {
                if let bill = pendingDeduct { Task { await requestDeduct(bill) } }
            }
        } message: {
            if let bill = pendingDeduct {
                Text("将请求从账户代扣 \(bill.yuan.map { MoneyFormat.format($0) } ?? "—") 元（\(String((bill.consumeDate ?? "").prefix(16)))）")
            }
        }
    }

    // MARK: - 余额

    private var balanceSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("账户余额 (元)")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text(displayBalance.map { "¥ \(MoneyFormat.format($0))" } ?? "¥ —")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(balanceSource)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.vertical, 4)

            // 拿到真实余额后「手动填写」就藏起来：估算值会被真实值覆盖，
            // 摆在那儿只会让人以为填了能改数字
            if canEstimate {
                Button {
                    // 预填**当前显示的余额**，不是上次填的初始值
                    editValue = displayBalance.map { MoneyFormat.format($0) }
                        ?? (Prefs.manualBalance.isEmpty ? "0" : Prefs.manualBalance)
                    showEditDialog = true
                } label: {
                    HStack {
                        Text("手动填写初始金额")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        } header: {
            Text(balanceTitle)
        }
    }

    // MARK: - 消费趋势

    @ViewBuilder private var trendSection: some View {
        Section {
            DisclosureGroup(isExpanded: $trendExpanded) {
                SpendingTrendCard(bills: store.bills, loading: store.loading && !store.loaded)
                    .padding(.vertical, 4)
            } label: {
                Text("统计详情")
            }
            .onChange(of: trendExpanded) { expanded in
                Prefs.trendCollapsed = !expanded
            }
        } header: {
            Text("消费趋势")
        }
    }

    // MARK: - 账单

    private var billsSection: some View {
        Section {
            if store.loading && !store.loaded {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .padding(.vertical, 12)
            } else if recent.isEmpty && store.billsError != nil {
                Button("获取账单失败，点按重试") {
                    Task { await store.reload() }
                }
            } else if recent.isEmpty && store.loaded {
                Text("暂无账单数据")
                    .foregroundStyle(.secondary)
            } else {
                // ⚠️ 在循环外取一次：`unpaidConsumeDates` 是计算属性，
                // 写进 ForEach 里的话每渲染一行就重建一次整个 Set
                let unpaidDates = deduct.unpaidConsumeDates
                ForEach(recent) { bill in
                    billRow(
                        bill,
                        unpaid: store.isDefaultBill(bill) && (bill.consumeDate.map { unpaidDates.contains($0) } ?? false),
                        deducting: store.isDefaultBill(bill) && deduct.deductingConsumeDate == bill.consumeDate,
                        onDeduct: { pendingDeduct = bill }
                    )
                }
            }

            if !recent.isEmpty, let error = store.billsError {
                Button(error) { Task { await store.reload() } }
                    .font(.system(size: 12))
            }
        } header: {
            Text("账单")
        } footer: {
            Text("最近 20 次消费记录")
        }
    }

    /// 账单行：点按整行看详情；未支付账单行内放独立的「请求代扣」按钮。
    /// List 行内多按钮必须用 borderless/plain 样式才能各自独立响应。
    private func billRow(
        _ bill: BillDTO,
        unpaid: Bool = false,
        deducting: Bool = false,
        onDeduct: @escaping () -> Void = {}
    ) -> some View {
        let typeColor: Color = bill.isDrinkingWaterBill
            ? Color(hex: 0x10B981)
            : (bill.deviceTypeLabel.contains("洗手台") ? Color(hex: 0xFF9800) : colors.accent)

        return HStack(alignment: .center) {
            Button {
                detailBill = bill
            } label: {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(bill.deviceEmoji) \(bill.displayNamePart)")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(colors.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Text(bill.deviceTypeLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(typeColor)
                        Text(String((bill.consumeDate ?? "").prefix(16)))
                            .font(.system(size: 12))
                            .foregroundStyle(colors.textSecondary)
                    }
                    Spacer(minLength: 12)
                    Text("-¥ \(bill.yuan.map { MoneyFormat.format($0) } ?? "—")")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(colors.danger)
                        .monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 只有服务端说这条**没扣成功**时才出现按钮。判断依据是
            // `/order/weixinScorePay/unPay/queryBill` 的返回，不去猜账单字段含义。
            if unpaid {
                Button {
                    onDeduct()
                } label: {
                    Text(deducting ? "扣款中…" : "请求代扣")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(deducting ? .secondary : colors.warning)
                }
                .buttonStyle(.borderless)
                .disabled(deducting)
            }
        }
    }

    // MARK: - 小组件打开账单

    /// 小组件/通知里点了某笔账单 → 定位并打开详情
    @MainActor private func openWidgetBill() async {
        guard let id = widgets.pendingBillID else { return }
        widgets.pendingBillID = nil
        guard !id.isEmpty else { return }
        func matchingBill() -> BillDTO? {
            if let exact = store.bills.first(where: { $0.id == id }) { return exact }
            let oldMatches = store.balanceBills.filter { $0.orderId == id }
            return oldMatches.count == 1 ? oldMatches[0] : nil
        }
        if let bill = matchingBill() { detailBill = bill; return }
        await store.reload()
        if let bill = matchingBill() { detailBill = bill }
        else { flow.toast = "未找到这笔账单，请刷新" }
    }

    // MARK: - 代扣

    /// 单笔代扣 + 结果文案。
    ///
    /// ⚠️ 结果未知**不能说失败**：请求可能已经发出去了，
    /// 说失败就是在鼓励用户再点一次 → 扣两次。
    private func requestDeduct(_ bill: BillDTO) async {
        guard store.isDefaultBill(bill) else { return }
        guard let date = bill.consumeDate, !date.isEmpty else {
            flow.toast = "账单信息不完整，无法代扣"
            return
        }
        switch await deduct.requestDeduct(consumeDate: date) {
        case .ok:
            flow.toast = "代扣成功"
        case let .failed(_, reason):
            flow.toast = reason ?? "代扣失败"
        case .unknown:
            flow.toast = "结果未知，请下拉刷新确认后再操作"
        }
    }

    // MARK: - 加载

    private func load() async {
        await store.loadIfNeeded()
        // 进页面拉一次未支付列表 —— 残留账单是服务端状态，只有它说了算
        await deduct.load()
        trendEnabled = Prefs.trendEnabled
    }
}



/// 账单详情抽屉 —— 高度实测自适应（与设备详情 sheet 同一套机制）
struct BillDetailSheet: View {
    let dto: BillDTO
    let onClose: () -> Void
    @Environment(\.appColors) private var colors
    @State private var contentHeight: CGFloat = 240

    /// 设计意图：抽屉底部刻意保留「拇指区」（与设备详情抽屉同一规范），
    /// 「完成」按钮悬在单手易触高度。有意设计，非高度误差。
    private let bottomThumbZone: CGFloat = 28

    private var detentHeight: CGFloat { max(200, contentHeight + 58 + bottomThumbZone) }

    /// 秒 → 「9分48秒」
    static func durationText(_ seconds: Int) -> String {
        let m = seconds / 60
        let s = seconds % 60
        return m > 0 ? "\(m)分\(s)秒" : "\(s)秒"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(dto.deviceEmoji)
                    .font(.system(size: 26))
                VStack(alignment: .leading, spacing: 2) {
                    Text("账单详情")
                        .font(.system(size: 18, weight: .bold))
                    Text(String((dto.consumeDate ?? "").prefix(19)))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("完成") { onClose() }
                    .font(.system(size: 14, weight: .medium))
            }
            .padding(.bottom, 12)

            Group {
                DetailRowView(label: "设备名", value: dto.displayNamePart)
                Divider().overlay(colors.border)
                DetailRowView(label: "设备类型", value: dto.deviceTypeLabel)
                Divider().overlay(colors.border)
                DetailRowView(label: "消费金额", value: "-¥ \(dto.yuan.map { MoneyFormat.format($0) } ?? "—")")
                Divider().overlay(colors.border)
                DetailRowView(label: "开始时间", value: String((dto.consumeDate ?? "").prefix(19)))
                // 结束时间取自 uploadDate（结算上传时刻）：
                // 正常结算时它≈真实关阀时间（实测差 4 秒），但宿舍是共享热水器，
                // 别人手机的设备先连上就会把后面几笔一起代上传（次日 19:00 左右），
                // 那种脏样本时长会超过 1 小时 → durationSeconds 返回 nil，
                // 这两行就一起不显示，避免给出假时间
                if let end = dto.uploadDate, !end.isEmpty, let seconds = dto.durationSeconds {
                    Divider().overlay(colors.border)
                    DetailRowView(label: "结束时间", value: String(end.prefix(19)))
                    Divider().overlay(colors.border)
                    DetailRowView(label: "用水时长", value: Self.durationText(seconds))
                }
                Divider().overlay(colors.border)
                DetailRowView(label: "订单号", value: dto.orderId ?? "-")
            }
            .padding(.vertical, 7)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            GeometryReader { g in
                Color.clear.preference(key: SheetContentHeightKey.self, value: g.size.height)
            }
        )
        .onPreferenceChange(SheetContentHeightKey.self) { contentHeight = $0 }
        .presentationDetents([.height(detentHeight)])
        .presentationDragIndicator(.visible)
    }
}
