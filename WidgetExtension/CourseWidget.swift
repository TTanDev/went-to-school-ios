import SwiftUI
import WidgetKit

struct KcbEntry: TimelineEntry {
    let date: Date
    let snapshot: CourseWidgetSnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> KcbEntry {
        KcbEntry(date: Date(), snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (KcbEntry) -> Void) {
        completion(KcbEntry(date: Date(), snapshot: loadSnapshot() ?? .preview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<KcbEntry>) -> Void) {
        let now = Date()
        let snapshot = loadSnapshot()
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: now)

        guard let snapshot else {
            // 还没数据：15 分钟后再试
            completion(Timeline(entries: [KcbEntry(date: now, snapshot: nil)],
                                policy: .after(now.addingTimeInterval(15 * 60))))
            return
        }

        // 关键：不要只给一条再请求"稍后刷新"。
        // .after() 只是请求，系统可能压后几十秒到几十分钟。
        // 把接下来三天的每个上课/下课时刻、每天零点都预先排成 entry，
        // 到点由系统直接切换，不需要唤醒扩展。
        var dates: Set<Date> = [now]
        for offset in 0...2 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfDay) else { continue }
            if day > now { dates.insert(day) }          // 零点：跨天时换日期
            // 23:00：开始显示第二天的课
            if let evening = calendar.date(byAdding: .hour, value: 23, to: day),
               evening > now {
                dates.insert(evening)
            }
            for item in snapshot.items(on: day) {
                for minutes in [item.startMin, item.endMin] {
                    if let date = calendar.date(byAdding: .minute, value: minutes, to: day),
                       date > now {
                        dates.insert(date)
                    }
                }
            }
        }

        let entries = dates.sorted().prefix(80).map {
            KcbEntry(date: $0, snapshot: snapshot)
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func loadSnapshot() -> CourseWidgetSnapshot? {
        guard let json = CourseSharedKeychain.load(account: CourseSharedKeychain.snapshotAccount,
                                                   group: CourseSharedKeychain.group),
              let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(CourseWidgetSnapshot.self, from: data)
    }
}

// MARK: - 背景

private struct MountainBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // 浅色：清透的白天蓝天；深色：深夜的深蓝
                LinearGradient(colors: scheme == .dark
                               ? [Color(red: 0.33, green: 0.47, blue: 0.66),
                                  Color(red: 0.22, green: 0.36, blue: 0.55),
                                  Color(red: 0.06, green: 0.15, blue: 0.28)]
                               : [Color(red: 0.62, green: 0.78, blue: 0.92),
                                  Color(red: 0.44, green: 0.62, blue: 0.84),
                                  Color(red: 0.24, green: 0.42, blue: 0.65)],
                               startPoint: .top, endPoint: .bottom)

                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.70))
                    p.addLine(to: CGPoint(x: w * 0.22, y: h * 0.60))
                    p.addLine(to: CGPoint(x: w * 0.42, y: h * 0.68))
                    p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.58))
                    p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.66))
                    p.addLine(to: CGPoint(x: w, y: h * 0.60))
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                }
                .fill((scheme == .dark
                       ? Color(red: 0.09, green: 0.22, blue: 0.38)
                       : Color(red: 0.20, green: 0.38, blue: 0.56)).opacity(0.85))

                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.84))
                    p.addLine(to: CGPoint(x: w * 0.30, y: h * 0.74))
                    p.addLine(to: CGPoint(x: w * 0.58, y: h * 0.82))
                    p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.73))
                    p.addLine(to: CGPoint(x: w, y: h * 0.80))
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                }
                .fill((scheme == .dark
                       ? Color(red: 0.05, green: 0.13, blue: 0.24)
                       : Color(red: 0.13, green: 0.28, blue: 0.45)).opacity(0.95))
            }
        }
    }
}

// MARK: - 视图

struct KcbWidgetView: View {
    let entry: KcbEntry

    private var calendar: Calendar { Calendar.current }

    /// 23:00 之后开始为第二天做准备
    private var isTomorrow: Bool {
        calendar.component(.hour, from: entry.date) >= 23
    }

    /// 展示用的参照日（今天或明天）
    private var referenceDate: Date {
        isTomorrow
            ? (calendar.date(byAdding: .day, value: 1, to: entry.date) ?? entry.date)
            : entry.date
    }

    private var nowMinutes: Int {
        // 看明天时所有课都还没上，用 -1 让"进行中"为空、"剩余"为全部
        if isTomorrow { return -1 }
        let c = calendar.dateComponents([.hour, .minute], from: entry.date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// 按参照日取课表，跨天也能拿到正确的那一天
    private var items: [CourseItem] { entry.snapshot?.items(on: referenceDate) ?? [] }
    private var remaining: [CourseItem] { items.filter { $0.endMin > nowMinutes } }
    private var ongoing: CourseItem? {
        items.first { nowMinutes >= $0.startMin && nowMinutes < $0.endMin }
    }

    /// 上面已经显示的课程数（主课 + 下一节预览）
    private var shownCount: Int {
        if entry.snapshot?.mode == 2 { return min(remaining.count, 3) }
        guard let course = headline else { return 0 }
        return nextCourse(after: course) == nil ? 1 : 2
    }

    /// 除了已显示的之外还剩几节；为 0 时整块隐藏
    private var extraCount: Int { max(remaining.count - shownCount, 0) }

    private var headline: CourseItem? {
        entry.snapshot?.mode == 1 ? remaining.first : (ongoing ?? remaining.first)
    }

    /// 日期始终是「今天」；过了零点 entry 本身就会换成新的一天
    private var dateText: String {
        let c = calendar.dateComponents([.month, .day], from: entry.date)
        return "\(c.month ?? 1)月\(c.day ?? 1)日"
    }
    private var weekdayText: String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let weekday = calendar.component(.weekday, from: entry.date)
        return names[(weekday - 1) % 7]
    }

    /// 日期必须钉成单行：这里被压窄时，SwiftUI 会把「11月30日」拆成
    /// 「11月30 / 日」两行，整个表头跟着塌
    private var headerDate: some View {
        Text(verbatim: dateText)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var textColor: Color {
        WidgetStyleStore.textColor(for: .kcbSmall) ?? .white
    }

    private var headerWeekday: some View {
        Text(verbatim: weekdayText)
            .font(.system(size: 11))
            .foregroundStyle(textColor.opacity(0.65))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 右上角不再放节次胶囊：节次已经在正文第一行，重复一遍只会挤占
            // 日期与星期的宽度。现在整行只服务一件事——把「11月30日 周一」说清楚
            HStack(spacing: 4) {
                headerDate
                headerWeekday
                Spacer(minLength: 2)
                // 只有「明天」这枚胶囊保留：它承载的是日期本身没说清的信息
                if isTomorrow {
                    Text("明天")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(textColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(textColor.opacity(0.24)))
                        .lineLimit(1)
                        .fixedSize()
                }
            }

            Spacer(minLength: 3)

            if items.isEmpty {
                Text(isTomorrow ? "明天没有课" : "今天没有课")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(textColor.opacity(0.65))
            } else if entry.snapshot?.mode == 2 {
                compactList
            } else if let course = headline {
                courseBlock(course)
                if let next = nextCourse(after: course) {
                    // 固定间距，让弹性留白只落在最底部（footer 隐藏时不会把两块撕开）
                    nextRow(next).padding(.top, 6)
                }
            } else {
                Text("今天的课结束了")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(textColor.opacity(0.65))
            }

            Spacer(minLength: 5)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .foregroundStyle(textColor)
        .containerBackground(for: .widget) {
            WidgetCustomBackgroundView(kind: .kcbSmall) { MountainBackground() }
        }
        .widgetURL(URL(string: "wenttoschool-widget://timetable"))
    }

    /// 重点：时间独占一行做大字，课名次之，地点一行
    private func courseBlock(_ course: CourseItem) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            // 时间退居次要：字号收小、降到 70% 不透明度
            // 正文第一行用节次而不是具体钟点：实际看课表时「9-10 节」比
            // 「19:30–21:00」更快对上自己的作息，也不用在脑子里换算
            Text(course.periodText)
                .font(.system(size: 13.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(textColor.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            // 课名是视觉中心：加大字重与字号，允许三行
            Text(course.name)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(3)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)

            if !detailLine(course).isEmpty {
                Text(detailLine(course))
                    .font(.system(size: 10.5))
                    .foregroundStyle(textColor.opacity(0.75))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
        }
    }

    private func nextRow(_ course: CourseItem) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(textColor.opacity(0.5))
            Text(course.periodText)
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(textColor.opacity(0.78))
            Text(course.name)
                .font(.system(size: 10))
                .foregroundStyle(textColor.opacity(0.78))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func nextCourse(after course: CourseItem) -> CourseItem? {
        items.first { $0.startMin >= course.endMin }
    }

    /// 只显示地点（找教室比记老师名字更常用）
    private func detailLine(_ course: CourseItem) -> String {
        course.room.isEmpty ? course.teacher : course.room
    }

    private var compactList: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(remaining.prefix(3)) { course in
                HStack(spacing: 6) {
                    Text(course.periodText)
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(textColor.opacity(0.85))
                    Text(course.name)
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if extraCount > 0 {
            Text("还有 \(extraCount) 堂课")
                .font(.system(size: 10))
                .foregroundStyle(textColor.opacity(0.6))
        }
    }
}

struct KcbWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KcbWidget", provider: Provider()) { entry in
            KcbWidgetView(entry: entry)
        }
        .configurationDisplayName("今日课表(小)")
        .description("显示今天的课程安排")
        .supportedFamilies([.systemSmall])
        // 系统默认再套 16pt 边距，会和自己的 padding 叠加，导致内容被压窄
        .contentMarginsDisabled()
    }
}

// MARK: - 中号课表小组件（4×2 竖排均匀分布）

struct KcbMediumWidgetView: View {
    let entry: KcbEntry

    private var calendar: Calendar { Calendar.current }
    private var isTomorrow: Bool { calendar.component(.hour, from: entry.date) >= 23 }
    private var referenceDate: Date {
        isTomorrow
            ? (calendar.date(byAdding: .day, value: 1, to: entry.date) ?? entry.date)
            : entry.date
    }
    private var items: [CourseItem] { entry.snapshot?.items(on: referenceDate) ?? [] }
    private var dayCourses: [CourseItem] { Array(items.prefix(5)) }

    private var dateText: String {
        let c = calendar.dateComponents([.month, .day], from: entry.date)
        return "\(c.month ?? 1)月\(c.day ?? 1)日"
    }
    private var weekdayText: String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let weekday = calendar.component(.weekday, from: entry.date)
        return names[(weekday - 1) % 7]
    }
    private var weekFooterText: String? {
        guard let snap = entry.snapshot else { return nil }
        let total = snap.effectiveTotalWeeks
        let current = min(max(snap.weekNumber(on: referenceDate), 1), total)
        return "第 \(current)/\(total) 周"
    }

    private var textColor: Color {
        WidgetStyleStore.textColor(for: .kcbMedium) ?? .white
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部：左侧月日+周几，右侧「明天」胶囊
            HStack(spacing: 5) {
                Text(verbatim: dateText)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(verbatim: weekdayText)
                    .font(.system(size: 12))
                    .foregroundStyle(textColor.opacity(0.68))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isTomorrow {
                    Text("明天")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(textColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(textColor.opacity(0.24)))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            // 中间：展示当天全部课程（最多 5 节），23:00 自动切到明天课表
            if entry.snapshot == nil {
                Text("打开 App 同步教务课表")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(textColor.opacity(0.75))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if dayCourses.isEmpty {
                Text(isTomorrow ? "明天没有课" : "今天没有课")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(textColor.opacity(0.75))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let count = dayCourses.count
                HStack(alignment: .top, spacing: count >= 4 ? 6 : 8) {
                    ForEach(dayCourses) { course in
                        courseColumn(course, columnCount: count)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Spacer(minLength: 5)

            // 底部居中：第 x/y 周
            if let weekFooterText {
                Text(weekFooterText)
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(textColor.opacity(0.75))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 14)
        .padding(.top, 11)
        .padding(.bottom, 8)
        .foregroundStyle(textColor)
        .containerBackground(for: .widget) {
            WidgetCustomBackgroundView(kind: .kcbMedium) { MountainBackground() }
        }
        .widgetURL(URL(string: "wenttoschool-widget://timetable"))
    }

    private func courseColumn(_ course: CourseItem, columnCount: Int) -> some View {
        let nameSize: CGFloat = columnCount <= 2 ? 13.5 : (columnCount == 3 ? 12 : 10.5)
        let periodSize: CGFloat = columnCount >= 4 ? 10 : 11
        let roomSize: CGFloat = columnCount >= 4 ? 9.5 : 10
        let detail = course.room.isEmpty ? course.teacher : course.room

        return VStack(spacing: 4) {
            Text(course.periodText)
                .font(.system(size: periodSize, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(textColor.opacity(0.8))
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 2)

            Text(course.name)
                .font(.system(size: nameSize, weight: .bold))
                .foregroundStyle(textColor)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.72)

            Spacer(minLength: 2)

            Text(detail.isEmpty ? " " : detail)
                .font(.system(size: roomSize))
                .foregroundStyle(textColor.opacity(0.76))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, columnCount >= 4 ? 5 : 7)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(textColor.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(textColor.opacity(0.18), lineWidth: 0.5)
        )
    }
}

struct KcbMediumWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KcbMediumWidget", provider: Provider()) { entry in
            KcbMediumWidgetView(entry: entry)
        }
        .configurationDisplayName("今日课表(中)")
        .description("横向排布今日剩余课程与当前周次")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}
