import SwiftUI
import UIKit

struct TimetableView: View {
    @EnvironmentObject private var model: AppModel

    /// 左侧时间轴宽度：表头与网格必须共用同一个值，否则列会错位
    private let timeGutter: CGFloat = 30

    @State private var week = 1
    @State private var selection: ClassSlot?
    @State private var pendingSelection: ClassSlot?
    @State private var isDetailSheetActive = false
    @State private var showLogin = false
    @State private var showWeekPicker = false
    /// 上一次自动跳周时用的「学期标识」，防止切 tab 的 onAppear 把用户
    /// 正在翻的周拽回当前周
    @State private var autoWeekKey: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerBar
                if let timetable = model.timetable {
                    content(timetable)
                } else {
                    emptyState
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $selection, onDismiss: handleDetailDismiss) { slot in
                CourseDetailSheet(
                    slot: slot,
                    displayName: displayName(for: slot),
                    displayRoom: displayRoom(for: slot),
                    timeText: timeText(for: slot),
                    color: effectiveCourseColor(
                        for: slot.name,
                        palette: CoursePalette(timetable: model.timetable)
                    )
                )
                .id(slot.id)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showLogin) { JwxtLoginView() }
        }
        .overlay(alignment: .topTrailing) { weekOverlay }
        .onAppear { autoSelectWeek() }
        .onChange(of: model.timetable?.firstMonday) { _, _ in autoSelectWeek() }
        .onChange(of: model.timetable?.updatedAt) { _, _ in
            week = min(max(week, 1), model.timetable?.totalWeeks ?? 1)
        }
    }

    /// 顶部单行标题栏：「课表」大标题与右上角切周胶囊严格同行垂直居中对齐
    private var headerBar: some View {
        HStack(alignment: .center) {
            Text("课表")
                .font(.largeTitle.bold())
                .foregroundStyle(.primary)
            Spacer()
            if model.timetable != nil {
                Button {
                    withAnimation(.easeOut(duration: 0.08)) {
                        showWeekPicker.toggle()
                    }
                } label: {
                    let pill = HStack(spacing: 4) {
                        Text("第 \(week) 周")
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)

                    if #available(iOS 26.0, *) {
                        pill.glassEffect(.regular.interactive(), in: .capsule)
                    } else {
                        pill
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            )
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    /// 课表第一次出现（含首登）或换了学期时，自动跳到当前周。
    /// 用 term + firstMonday 做标识，所以普通刷新和切 tab 都不会重跳；
    /// 手动校准第一周时标识会变，也会重新跳到当前周，方便立刻确认周次
    private func autoSelectWeek() {
        guard let timetable = model.timetable else {
            autoWeekKey = nil
            return
        }
        let key = "\(timetable.term)|\(timetable.firstMonday.timeIntervalSince1970)"
        guard key != autoWeekKey else { return }
        autoWeekKey = key
        week = min(max(timetable.weekOf(Date()), 1), timetable.totalWeeks)
    }

    @Environment(\.colorScheme) private var colorScheme

    /// 自绘浮层：贴着胶囊展开，点空白立刻收起（系统 popover 在 iPhone 上
    /// 呈现/消失动画期间会屏蔽外部触摸，导致约一秒不跟手）
    @ViewBuilder
    private var weekOverlay: some View {
        if showWeekPicker, let timetable = model.timetable {
            ZStack(alignment: .topTrailing) {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture { closeWeekPicker() }

                WeekBubbleMenu(
                    totalWeeks: timetable.totalWeeks,
                    currentWeek: model.currentWeek,
                    week: $week,
                    onSelect: closeWeekPicker
                )
                .padding(.top, 54)   // 让浮层贴在胶囊正下方
                .padding(.trailing, 12)
                .transition(.opacity)
            }
        }
    }

    private func closeWeekPicker() {
        withAnimation(.easeOut(duration: 0.08)) {
            showWeekPicker = false
        }
    }

    // MARK: - 主体

    private func content(_ timetable: Timetable) -> some View {
        let palette = CoursePalette(timetable: timetable)
        // 列宽只在这里算一次，表头和每一页网格共用，避免各算各的导致错位
        return GeometryReader { geo in
            let columnWidth = (geo.size.width - timeGutter) / 7
            VStack(spacing: 0) {
                weekStrip(timetable, columnWidth: columnWidth)
                Divider()
                GeometryReader { pagerGeo in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(1...max(timetable.totalWeeks, 1), id: \.self) { value in
                                grid(timetable, week: value, palette: palette,
                                     columnWidth: columnWidth)
                                    .frame(width: pagerGeo.size.width,
                                           height: pagerGeo.size.height)
                                    .id(value)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollIndicators(.hidden)
                    .scrollPosition(id: Binding(
                        get: { week },
                        set: { if let value = $0 { week = value } }
                    ), anchor: .center)
                }
            }
        }
    }

    private func weekStrip(_ timetable: Timetable, columnWidth: CGFloat) -> some View {
        let calendar = Calendar.current
        let monday = timetable.monday(ofWeek: week)
        return HStack(alignment: .top, spacing: 0) {
            // 高度必须钉死：Color 在两个方向都是弹性的，只给 width 会在 VStack 里
            // 吃掉剩余高度，把日期挤到一大片空白中间。
            // 这里不再标年份：学期是连续的，看到「1-04」就知道是明年，写出来是废话
            Color.clear.frame(width: timeGutter, height: 1)
            ForEach(0..<7, id: \.self) { index in
                let date = calendar.date(byAdding: .day, value: index, to: monday) ?? monday
                let isToday = calendar.isDateInToday(date)
                VStack(spacing: 3) {
                    Text(weekdayName(index + 1))
                        .font(.caption2)
                        .foregroundStyle(isToday ? Color.accentColor : .secondary)
                    // 直接写「月-日」而不是只写日号：月份是日期本身的一部分，
                    // 不用额外加标签，跨月周也自然读得出来（11-30 → 12-01）
                    Text(isToday ? "今天" : monthDay(date))
                        .font(.caption2)
                        .fontWeight(isToday ? .semibold : .regular)
                        .monospacedDigit()
                        .foregroundStyle(isToday ? Color.accentColor : .secondary)
                }
                .frame(width: columnWidth)
            }
        }
        .padding(.vertical, 6)
    }

    private func monthDay(_ date: Date) -> String {
        let calendar = Calendar.current
        return String(format: "%d-%02d",
                      calendar.component(.month, from: date),
                      calendar.component(.day, from: date))
    }

    private func grid(_ timetable: Timetable, week: Int, palette: CoursePalette,
                      columnWidth: CGFloat) -> some View {
        let rows = timetable.maxPeriod
        let slots = timetable.slots(inWeek: week)
        let isCurrentWeek = timetable.weekOf(Date()) == week
        let todayIndex = isoWeekday(Date())

        return GeometryReader { geo in
            // 行高只算一次，网格线和色块都用它，保证严丝合缝
            let rowHeight = max(geo.size.height / CGFloat(rows), 44)
            let totalHeight = rowHeight * CGFloat(rows)

            ScrollView(.vertical, showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    // 网格线交给 Canvas 按坐标精确绘制，不参与布局分配
                    Canvas { context, size in
                        var path = Path()
                        for i in 1..<rows {
                            let y = CGFloat(i) * rowHeight - 0.25
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                        }
                        for i in 0...7 {
                            let x = timeGutter + CGFloat(i) * columnWidth - 0.25
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: size.height))
                        }
                        context.stroke(path,
                                       with: .color(Color(.separator).opacity(0.7)),
                                       lineWidth: 0.5)
                    }
                    .frame(width: geo.size.width, height: totalHeight)
                    .allowsHitTesting(false)

                    HStack(alignment: .top, spacing: 0) {
                        timeLabels(rows: rows, rowHeight: rowHeight)
                            .frame(width: timeGutter)

                        ForEach(1...7, id: \.self) { day in
                            dayColumn(
                                slots: slots.filter { $0.day == day },
                                rowHeight: rowHeight,
                                columnWidth: columnWidth,
                                totalHeight: totalHeight,
                                highlight: isCurrentWeek && day == todayIndex,
                                palette: palette
                            )
                        }
                    }
                    .frame(width: geo.size.width, height: totalHeight, alignment: .topLeading)
                }
                .frame(width: geo.size.width, height: totalHeight)
                .overlay(alignment: .bottom) {
                    if slots.isEmpty {
                        Text("本周没有课")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .padding(.bottom, 24)
                    }
                }
            }
        }
    }

    private func timeLabels(rows: Int, rowHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(1...rows, id: \.self) { i in
                Text(model.period(i)?.startLabel ?? "")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    // 内边距必须在 frame 之前：否则每格实际高度变成 rowHeight + 3，
                    // 行数一多就累积偏移
                    .padding(.top, 4)
                    .frame(height: rowHeight, alignment: .top)
            }
        }
    }

    private func dayColumn(slots: [ClassSlot], rowHeight: CGFloat,
                           columnWidth: CGFloat, totalHeight: CGFloat, highlight: Bool,
                           palette: CoursePalette) -> some View {
        ZStack(alignment: .topLeading) {
            if highlight {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.045))
                    .frame(width: columnWidth, height: totalHeight)
            }

            ForEach(layout(slots), id: \.slot.id) { placed in
                let laneWidth = columnWidth / CGFloat(placed.lanes)
                let blockHeight = rowHeight * CGFloat(placed.slot.length) - 1
                let custom = model.courseCustomizations[placed.slot.name]
                let customColor = custom?.colorHex.flatMap { WidgetStyleStore.color(fromHex: $0) }
                let color = customColor ?? palette.color(for: placed.slot.name, scheme: colorScheme)
                let foreground: Color = customColor != nil && color.isLightCourseColor
                    ? Color(red: 0.08, green: 0.08, blue: 0.1)
                    : .white
                CourseBlock(
                    slot: placed.slot,
                    color: color,
                    displayName: displayName(for: placed.slot),
                    displayRoom: displayRoom(for: placed.slot),
                    foreground: foreground
                )
                .frame(width: laneWidth - 1, height: blockHeight)
                .contentShape(Rectangle())
                .onTapGesture { presentDetail(for: placed.slot) }
                .position(
                    x: laneWidth * (CGFloat(placed.lane) + 0.5),
                    y: rowHeight * CGFloat(placed.slot.startPeriod - 1) + blockHeight / 2 + 0.5
                )
            }
        }
        .frame(width: columnWidth, height: totalHeight, alignment: .topLeading)
    }

    private func presentDetail(for slot: ClassSlot) {
        if isDetailSheetActive {
            pendingSelection = slot
        } else {
            selection = slot
            isDetailSheetActive = true
        }
    }

    private func handleDetailDismiss() {
        isDetailSheetActive = false
        guard let pending = pendingSelection else { return }
        pendingSelection = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            selection = pending
            isDetailSheetActive = true
        }
    }

    private func effectiveCourseColor(for name: String, palette: CoursePalette) -> Color {
        if let hex = model.courseCustomizations[name]?.colorHex,
           let customColor = WidgetStyleStore.color(fromHex: hex) {
            return customColor
        }
        return palette.color(for: name, scheme: colorScheme)
    }

    private func displayName(for slot: ClassSlot) -> String {
        let alias = model.courseCustomizations[slot.name]?.displayName ?? ""
        return alias.isEmpty ? slot.name : alias
    }

    private func displayRoom(for slot: ClassSlot) -> String {
        let alias = model.courseCustomizations[slot.name]?.resolvedRoomAlias(for: slot.room) ?? ""
        return alias.isEmpty ? slot.room : alias
    }

    // MARK: - 空状态

    private var emptyState: some View {
        ContentUnavailableView {
            Label("还没有课表", systemImage: "calendar")
        } description: {
            Text("用学号登录教务系统，自动获取本学期课表")
        } actions: {
            Button("登录并获取") { showLogin = true }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - 逻辑

    private func timeText(for slot: ClassSlot) -> String {
        guard let a = model.period(slot.startPeriod),
              let b = model.period(slot.endPeriod) else { return "" }
        return "\(a.startLabel)–\(b.endLabel)"
    }

    private func isoWeekday(_ date: Date) -> Int {
        let weekday = Calendar.current.component(.weekday, from: date)
        return (weekday + 5) % 7 + 1
    }

    private func weekdayName(_ index: Int) -> String {
        ["一", "二", "三", "四", "五", "六", "日"][max(0, min(6, index - 1))]
    }

    private struct Placed {
        let slot: ClassSlot
        let lane: Int
        let lanes: Int
    }

    private func layout(_ slots: [ClassSlot]) -> [Placed] {
        guard !slots.isEmpty else { return [] }
        let sorted = slots.sorted { $0.startPeriod < $1.startPeriod }
        var clusters: [[ClassSlot]] = []
        for slot in sorted {
            if let last = clusters.last {
                let maxEnd = last.map(\.endPeriod).max() ?? 0
                if slot.startPeriod <= maxEnd {
                    clusters[clusters.count - 1].append(slot)
                } else {
                    clusters.append([slot])
                }
            } else {
                clusters.append([slot])
            }
        }

        var result: [Placed] = []
        for cluster in clusters {
            var laneEnds: [Int] = []
            var laneOf: [String: Int] = [:]
            for slot in cluster {
                var lane = -1
                for (i, end) in laneEnds.enumerated() where end < slot.startPeriod {
                    lane = i
                    break
                }
                if lane == -1 {
                    laneEnds.append(slot.endPeriod)
                    lane = laneEnds.count - 1
                } else {
                    laneEnds[lane] = slot.endPeriod
                }
                laneOf[slot.id] = lane
            }
            for slot in cluster {
                result.append(Placed(slot: slot, lane: laneOf[slot.id] ?? 0, lanes: laneEnds.count))
            }
        }
        return result
    }
}

// MARK: - 周次浮层

/// 19 周一次全显示：不滚动，所以不存在"先画第一周再跳过去"的闪烁
struct WeekBubbleMenu: View {
    let totalWeeks: Int
    let currentWeek: Int
    @Binding var week: Int
    let onSelect: () -> Void

    private let columns = Array(repeating: GridItem(.fixed(42), spacing: 6), count: 5)

    var body: some View {
        VStack(spacing: 0) {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(1...max(totalWeeks, 1), id: \.self) { value in
                    cell(value)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
        .frame(width: 260)
        .background(.regularMaterial,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
    }

    private func cell(_ value: Int) -> some View {
        let isSelected = value == week
        let isCurrent = value == currentWeek
        return Button {
            week = value
            onSelect()
        } label: {
            Text("\(value)")
                .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.white
                                 : (isCurrent ? Color.accentColor : Color.primary))
                .frame(width: 42, height: 38)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isSelected ? Color.accentColor
                              : (isCurrent ? Color.accentColor.opacity(0.12)
                                 : Color.primary.opacity(0.06)))
                }
                .overlay {
                    if isCurrent && !isSelected {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 事件条

struct CourseBlock: View {
    let slot: ClassSlot
    let color: Color
    let displayName: String
    let displayRoom: String
    let foreground: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(displayName)
                .font(.system(size: slot.length == 1 ? 9.5 : 11, weight: .semibold))
                .lineLimit(slot.length == 1 ? 2 : 5)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)

            if !displayRoom.isEmpty {
                Text(displayRoom)
                    .font(.system(size: 9))
                    .lineLimit(2)
                    .minimumScaleFactor(0.65)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(foreground.opacity(0.92))
            }

            if slot.length >= 3, !slot.teacher.isEmpty {
                Text(slot.teacher)
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .foregroundStyle(foreground.opacity(0.85))
            }
        }
        .foregroundStyle(foreground)
        // alignment: .leading 让内容在垂直方向居中，上下留白对称，不会"下面空一块"
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(color, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

// MARK: - 课程详情

struct CourseDetailSheet: View {
    let slot: ClassSlot
    let displayName: String
    let displayRoom: String
    let timeText: String
    let color: Color

    @Environment(\.dismiss) private var dismiss

    private var weekdayText: String {
        ["一", "二", "三", "四", "五", "六", "日"][max(0, min(6, slot.day - 1))]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("时间",
                                   value: "周\(weekdayText) 第\(slot.startPeriod)-\(slot.endPeriod)节"
                                       + (timeText.isEmpty ? "" : "  \(timeText)"))
                    if !displayRoom.isEmpty {
                        LabeledContent("地点", value: displayRoom)
                    }
                    if !slot.teacher.isEmpty {
                        LabeledContent("教师", value: slot.teacher)
                    }
                    if !slot.weeksLabel.isEmpty {
                        LabeledContent("周次", value: "\(slot.weeksLabel) 周")
                    }
                }
            }
            .navigationTitle(displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    Circle().fill(color).frame(width: 8, height: 8)
                }
            }
        }
    }
}

// MARK: - 课程配色

struct CoursePalette {
    private let indexByName: [String: Int]

    /// 12 个等距色相（每 30°），相邻分配给课程时用互质步长 5 打散到 150°，
    /// 再按序号奇偶切换明暗，保证任意两门课既不同色相也不同深浅。
    private static let hueSteps = 12
    private static let stride = 5

    init(timetable: Timetable?) {
        let names = Set((timetable?.slots ?? []).map(\.name)).sorted()
        var map: [String: Int] = [:]
        for (index, name) in names.enumerated() { map[name] = index }
        indexByName = map
    }

    func color(for name: String, scheme: ColorScheme) -> Color {
        let index = indexByName[name] ?? 0
        let slot = (index * Self.stride) % Self.hueSteps
        // 同色相被复用时（课程数 > 12）逐轮压暗，避免完全重复
        let round = index / Self.hueSteps
        let hue = Double(slot) / Double(Self.hueSteps) + 0.02

        // 关键：相邻色相（相差 30°）必然落在不同的明暗档上。
        // 步长 5 与 12 互质，相差 1 个色相的课程，其 index 相差 5（奇数），
        // 所以奇偶档位一定相反 —— 一个亮而淡，一个深而艳。
        let isLightTone = index % 2 == 0
        let brightness: Double = {
            if scheme == .dark {
                return (isLightTone ? 0.72 : 0.46) - Double(round) * 0.06
            }
            return (isLightTone ? 0.92 : 0.62) - Double(round) * 0.06
        }()
        let saturation: Double = isLightTone ? 0.52 : 0.86
        return Color(hue: hue, saturation: saturation, brightness: max(brightness, 0.28))
    }
}


private extension Color {
    /// 判断自定义格子颜色的亮度，用于自动切换浅色/深色文字
    var isLightCourseColor: Bool {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.62
    }
}
