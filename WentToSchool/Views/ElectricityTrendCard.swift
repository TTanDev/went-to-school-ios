import SwiftUI

/// 电费余额折线图（套用消费趋势折线图样式，支持 7 天跨度、单天多条记录、缺天无折点、截止最后有效日）。
struct ElectricityTrendCard: View {
    let records: [ElectricityHistoryPoint]

    @Environment(\.appColors) private var colors
    @State private var selectedIndex: Int?

    private struct PlotPoint: Identifiable {
        let id: Int
        /// 归一化 X 位置 [0, 1]，用于 7 天槽位从最左开始排布并在缺天/提前截止时保留真实间距
        let xFraction: CGFloat
        let value: Double
        let axisLabel: String
        let detailLabel: String
    }

    private struct ChartData {
        let points: [PlotPoint]
        let isSingleDay: Bool
        let rangeSubtitle: String
    }

    private var chartData: ChartData {
        let sorted = records.filter { $0.value.isFinite }.sorted { $0.recordedAt < $1.recordedAt }
        guard let latest = sorted.last else {
            return ChartData(points: [], isSingleDay: false, rangeSubtitle: "近 7 天余额变化")
        }

        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        let lastDay = cal.startOfDay(for: latest.recordedAt)
        let windowStart = cal.date(byAdding: .day, value: -6, to: lastDay) ?? lastDay

        let inWindow = sorted.filter {
            let d = cal.startOfDay(for: $0.recordedAt)
            return d >= windowStart && d <= lastDay
        }
        guard !inWindow.isEmpty else {
            return ChartData(points: [], isSingleDay: false, rangeSubtitle: "近 7 天余额变化")
        }

        let grouped = Dictionary(grouping: inWindow) { cal.startOfDay(for: $0.recordedAt) }
        let days = grouped.keys.sorted()

        // 仅有一天的查询记录：展示该天所有查询记录
        if days.count == 1, let onlyDay = days.first {
            let dayRecs = (grouped[onlyDay] ?? []).sorted { $0.recordedAt < $1.recordedAt }
            let total = dayRecs.count
            let pts = dayRecs.enumerated().map { idx, rec -> PlotPoint in
                // 单条记录靠最左；多条记录在 7 槽/等分范围内从左向右排布
                let frac: CGFloat = total <= 1 ? 0 : CGFloat(idx) / CGFloat(total - 1)
                return PlotPoint(
                    id: idx,
                    xFraction: frac,
                    value: rec.value,
                    axisLabel: timeText(rec.recordedAt),
                    detailLabel: "\(shortDate(rec.recordedAt)) \(timeText(rec.recordedAt))"
                )
            }
            return ChartData(
                points: pts,
                isSingleDay: true,
                rangeSubtitle: "\(shortDate(onlyDay)) 查询记录（\(dayRecs.count) 次）"
            )
        }

        // 多天（最多 7 天跨度）：取每天最后一次查询的余额作为折点；
        // 从最左（槽位 0）开始排第一天，缺天不放折点，截止在最后有数据的那天。
        let firstDay = days.first!
        let pts = days.enumerated().compactMap { idx, day -> PlotPoint? in
            guard let lastRec = grouped[day]?.max(by: { $0.recordedAt < $1.recordedAt }) else { return nil }
            let slot = max(0, min(6, cal.dateComponents([.day], from: firstDay, to: day).day ?? 0))
            return PlotPoint(
                id: idx,
                xFraction: CGFloat(slot) / 6.0,
                value: lastRec.value,
                axisLabel: shortDate(day),
                detailLabel: shortDate(day)
            )
        }
        return ChartData(
            points: pts,
            isSingleDay: false,
            rangeSubtitle: "近 7 天余额变化（每日末次）"
        )
    }

    var body: some View {
        let data = chartData
        let accent = Color.orange

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(selectedText(data))
                    .font(.system(size: 12, weight: selectedIndex == nil ? .regular : .medium))
                    .foregroundStyle(selectedIndex == nil ? colors.textSecondary : colors.textPrimary)
                    .lineLimit(1)
                Spacer()
                if let latest = data.points.last {
                    Text(String(format: "%.2f 度", latest.value))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                        .monospacedDigit()
                }
            }
            .padding(.top, 6)

            if !data.points.isEmpty {
                GeometryReader { geo in
                    let inset: CGFloat = 6
                    Canvas { ctx, size in
                        let topInset: CGFloat = 10
                        let bottomInset: CGFloat = 10
                        let bottom = size.height - bottomInset
                        let usable = max(bottom - topInset, 1)

                        let values = data.points.map(\.value)
                        let rawMin = values.min() ?? 0
                        let rawMax = values.max() ?? 1
                        let minY: Double
                        let maxY: Double
                        if abs(rawMax - rawMin) < 0.01 {
                            minY = 0
                            maxY = max(rawMax * 1.35, 1)
                        } else {
                            let pad = max((rawMax - rawMin) * 0.2, 0.5)
                            minY = max(0, rawMin - pad)
                            maxY = rawMax + pad
                        }
                        let spanY = max(maxY - minY, 0.01)

                        func position(_ p: PlotPoint) -> CGPoint {
                            let x = inset + p.xFraction * max(size.width - inset * 2, 1)
                            let ratio = CGFloat((p.value - minY) / spanY).clamped(to: 0...1)
                            return CGPoint(x: x, y: bottom - usable * ratio)
                        }

                        if data.points.count >= 2 {
                            var line = Path()
                            var area = Path()
                            for (i, pt) in data.points.enumerated() {
                                let p = position(pt)
                                if i == 0 {
                                    line.move(to: p)
                                    area.move(to: CGPoint(x: p.x, y: bottom))
                                    area.addLine(to: p)
                                } else {
                                    line.addLine(to: p)
                                    area.addLine(to: p)
                                }
                            }
                            if let lastPt = data.points.last {
                                let lastPos = position(lastPt)
                                area.addLine(to: CGPoint(x: lastPos.x, y: bottom))
                                area.closeSubpath()
                            }
                            ctx.fill(area, with: .color(accent.opacity(0.12)))
                            ctx.stroke(line, with: .color(accent), lineWidth: 2.5)
                        }

                        for (i, pt) in data.points.enumerated() {
                            let p = position(pt)
                            let selected = i == selectedIndex
                            let r: CGFloat = selected ? 5 : 3.2
                            ctx.fill(
                                Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                                with: .color(accent)
                            )
                            let ri: CGFloat = selected ? 2 : 1.2
                            ctx.fill(
                                Path(ellipseIn: CGRect(x: p.x - ri, y: p.y - ri, width: ri * 2, height: ri * 2)),
                                with: .color(colors.card)
                            )
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { v in
                                let usableW = max(geo.size.width - inset * 2, 1)
                                var bestIdx = 0
                                var bestDist = CGFloat.greatestFiniteMagnitude
                                for (i, pt) in data.points.enumerated() {
                                    let px = inset + pt.xFraction * usableW
                                    let d = abs(v.location.x - px)
                                    if d < bestDist {
                                        bestDist = d
                                        bestIdx = i
                                    }
                                }
                                selectedIndex = bestIdx
                            }
                    )
                }
                .frame(height: 126)

                // 横轴标签：按实际折点 X 位置对齐（最多 5 个）
                GeometryReader { geo in
                    let inset: CGFloat = 6
                    let usableW = max(geo.size.width - inset * 2, 1)
                    let labelIndices = axisIndices(count: data.points.count, maxLabels: 5)
                    ZStack(alignment: .leading) {
                        ForEach(labelIndices, id: \.self) { idx in
                            let pt = data.points[idx]
                            let px = inset + pt.xFraction * usableW
                            Text(pt.axisLabel)
                                .font(.system(size: 10))
                                .foregroundStyle(colors.textSecondary)
                                .position(x: min(max(px, 16), geo.size.width - 16), y: 7)
                        }
                    }
                }
                .frame(height: 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: records.count) { _, _ in
            selectedIndex = nil
        }
    }

    private func selectedText(_ data: ChartData) -> String {
        guard let i = selectedIndex, i >= 0, i < data.points.count else {
            return data.rangeSubtitle
        }
        let p = data.points[i]
        return String(format: "%@  %.2f 度", p.detailLabel, p.value)
    }

    private func axisIndices(count: Int, maxLabels: Int) -> [Int] {
        guard count > 0, maxLabels > 0 else { return [] }
        if count <= maxLabels { return Array(0..<count) }
        let step = Double(count - 1) / Double(maxLabels - 1)
        var out: [Int] = []
        for i in 0..<maxLabels {
            let v = Int((Double(i) * step).rounded())
            if !out.contains(v) { out.append(v) }
        }
        return out
    }

    private func shortDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "M/d"
        return f.string(from: d)
    }

    private func timeText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
