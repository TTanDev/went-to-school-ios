import Foundation
import Security
import SwiftUI
import UIKit
import WidgetKit

/// 课表小组件共享数据（App 写入，Widget 读取）。
/// 存整学期课表，由小组件按渲染时间自行计算今天/本周。
struct CourseWidgetSlot: Codable {
    let name: String
    let room: String
    let teacher: String
    let day: Int          // 1 = 周一 … 7 = 周日
    let startPeriod: Int
    let endPeriod: Int
    let weeks: [Int]
}

/// 单门课程的外观自定义（按原始课名持久化；nil 表示跟随默认配色/不覆盖显示名）
struct CourseCustomization: Codable, Equatable {
    var colorHex: String? = nil
    var displayName: String? = nil
    /// 旧版本单教室备注，保留用于迁移兼容
    var roomName: String? = nil
    /// 按原教室分别设置的备注：key 为课表中的原始教室名
    var roomAliases: [String: String]? = nil

    var normalizedRoomAliases: [String: String] {
        var result: [String: String] = [:]
        for (key, value) in roomAliases ?? [:] {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                result[key] = trimmed
            }
        }
        return result
    }

    func resolvedRoomAlias(for originalRoom: String) -> String? {
        let aliases = normalizedRoomAliases
        if !aliases.isEmpty {
            return aliases[originalRoom]
        }
        let legacy = (roomName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return legacy.isEmpty ? nil : legacy
    }

    var isCustomized: Bool {
        colorHex != nil
            || !(displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !(roomName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !normalizedRoomAliases.isEmpty
    }
}

enum CourseCustomizationStore {
    private static let key = "wts_course_customizations_v1"

    static func load() -> [String: CourseCustomization] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let map = try? JSONDecoder().decode([String: CourseCustomization].self, from: data) else {
            return [:]
        }
        return map
    }

    static func save(_ map: [String: CourseCustomization]) {
        guard let data = try? JSONEncoder().encode(map) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

struct CourseWidgetSnapshot: Codable {
    /// 第一周周一（timeIntervalSince1970）
    let firstMonday: Double
    let mode: Int
    let totalWeeks: Int?
    let slots: [CourseWidgetSlot]

    init(firstMonday: Double, mode: Int, totalWeeks: Int? = nil, slots: [CourseWidgetSlot]) {
        self.firstMonday = firstMonday
        self.mode = mode
        self.totalWeeks = totalWeeks
        self.slots = slots
    }

    static var preview: CourseWidgetSnapshot {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekday = calendar.component(.weekday, from: today)
        let isoDay = (weekday + 5) % 7 + 1
        let monday = calendar.date(byAdding: .day, value: -(isoDay - 1), to: today) ?? today
        return CourseWidgetSnapshot(
            firstMonday: monday.timeIntervalSince1970,
            mode: 0,
            totalWeeks: 20,
            slots: [
                CourseWidgetSlot(name: "计算机科学", room: "东 101", teacher: "张三风",
                                 day: isoDay, startPeriod: 1, endPeriod: 2, weeks: [1]),
                CourseWidgetSlot(name: "工业机器人技术", room: "经管 201", teacher: "李四凤",
                                 day: isoDay, startPeriod: 3, endPeriod: 4, weeks: [1]),
                CourseWidgetSlot(name: "电机与电气控制", room: "文管 303", teacher: "王五妹",
                                 day: isoDay, startPeriod: 5, endPeriod: 6, weeks: [1]),
                CourseWidgetSlot(name: "可编程控制器", room: "实训 109", teacher: "赵六六",
                                 day: isoDay, startPeriod: 7, endPeriod: 8, weeks: [1])
            ]
        )
    }
}

/// 课表小组件渲染用的一节课
struct CourseItem: Identifiable {
    var id: String { "\(name)-\(startMin)-\(room)" }

    let name: String
    let room: String
    let teacher: String
    let periodLabel: String   // 上午第1-2节课
    let timeLabel: String     // 08:40–10:10
    let startMin: Int
    let endMin: Int

    var periodText: String {
        let digits = periodLabel.filter { $0.isNumber || $0 == "-" }
        return digits.isEmpty ? timeLabel : "\(digits) 节"
    }
}

extension CourseWidgetSnapshot {
    var effectiveTotalWeeks: Int {
        max(totalWeeks ?? slots.flatMap(\.weeks).max() ?? 20, 1)
    }

    func weekNumber(on date: Date) -> Int {
        let calendar = Calendar.current
        let base = calendar.startOfDay(for: Date(timeIntervalSince1970: firstMonday))
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: base, to: day).day ?? 0
        return Int(floor(Double(days) / 7.0)) + 1
    }

    func items(on date: Date) -> [CourseItem] {
        let calendar = Calendar.current
        let week = weekNumber(on: date)

        let weekday = calendar.component(.weekday, from: date)
        let isoDay = (weekday + 5) % 7 + 1

        return slots
            .filter { $0.day == isoDay && $0.weeks.contains(week) }
            .sorted { $0.startPeriod < $1.startPeriod }
            .compactMap { slot in
                guard let from = PeriodSchedule.slot(slot.startPeriod),
                      let to = PeriodSchedule.slot(slot.endPeriod) else { return nil }
                let part = from.start < 12 * 60 ? "上午"
                    : (from.start < 18 * 60 ? "下午" : "晚上")
                return CourseItem(
                    name: slot.name,
                    room: slot.room,
                    teacher: slot.teacher,
                    periodLabel: "\(part)第\(slot.startPeriod)-\(slot.endPeriod)节课",
                    timeLabel: PeriodSchedule.range(from: slot.startPeriod, to: slot.endPeriod),
                    startMin: from.start,
                    endMin: to.end
                )
            }
    }
}

/// 课表与教务账号共享钥匙串
enum CourseSharedKeychain {
    static let group = "D7U92Q8Z6F.wenttoschool.shared"
    static let service = "WentToSchool.Academic"
    static let snapshotAccount = "course_widget_snapshot"

    static func save(_ value: String, account: String, group: String? = nil) {
        guard let data = value.data(using: .utf8) else { return }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }

        let attributes: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    static func load(account: String, group: String? = nil) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String, group: String? = nil) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - 小组件自定义样式（自定义背景图 + 文字颜色）

/// 全部 5 个桌面小组件定义（与 WidgetBundle 中 kind 一一对应）
enum WtsWidgetKind: String, CaseIterable, Identifiable {
    case kcbSmall = "KcbWidget"
    case kcbMedium = "KcbMediumWidget"
    case electricity = "WtsElectricity"
    case showerCompact = "WtsShowerCompact"
    case showerMulti = "WtsShowerMulti"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .kcbSmall: return "今日课表(小)"
        case .kcbMedium: return "今日课表(中)"
        case .electricity: return "宿舍电费"
        case .showerCompact: return "洗刷刷 · 设备"
        case .showerMulti: return "洗刷刷 · 多功能"
        }
    }

    var sizeLabel: String {
        switch self {
        case .kcbMedium, .showerMulti: return "4×2"
        default: return "2×2"
        }
    }

    var subtitle: String {
        switch self {
        case .kcbSmall: return "查看当前与下一节课程"
        case .kcbMedium: return "横向展示当天全部课程与周次"
        case .electricity: return "查看宿舍剩余电量（免登录模式）"
        case .showerCompact: return "查看热水器状态并一键开/关阀"
        case .showerMulti: return "设备控制、余额与近期账单切换"
        }
    }

    var symbol: String {
        switch self {
        case .kcbSmall: return "calendar"
        case .kcbMedium: return "calendar.day.timeline.left"
        case .electricity: return "bolt.fill"
        case .showerCompact: return "drop.fill"
        case .showerMulti: return "rectangle.split.2x1.fill"
        }
    }
}

struct WidgetCustomStyle: Codable, Equatable {
    var hasCustomBackground: Bool = false
    /// 六位十六进制色值（如 "#FFFFFF"），nil 表示使用默认文字颜色
    var textColorHex: String? = nil

    var isCustomized: Bool {
        hasCustomBackground || (textColorHex?.isEmpty == false)
    }
}

enum WidgetStyleStore {
    static let appGroupID = "group.com.hualala.wenttoschool"

    private static var rootDir: URL? {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            return nil
        }
        let dir = base.appendingPathComponent("WidgetStyles", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private static var metaURL: URL? {
        rootDir?.appendingPathComponent("styles.json")
    }

    private static func imageURL(for kind: WtsWidgetKind) -> URL? {
        rootDir?.appendingPathComponent("bg_\(kind.rawValue).jpg")
    }

    private static func loadAll() -> [String: WidgetCustomStyle] {
        guard let url = metaURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: WidgetCustomStyle].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveAll(_ map: [String: WidgetCustomStyle]) {
        guard let url = metaURL,
              let data = try? JSONEncoder().encode(map) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func style(for kind: WtsWidgetKind) -> WidgetCustomStyle {
        loadAll()[kind.rawValue] ?? WidgetCustomStyle()
    }

    static func textColor(for kind: WtsWidgetKind) -> Color? {
        color(fromHex: style(for: kind).textColorHex)
    }

    static func backgroundImage(for kind: WtsWidgetKind) -> UIImage? {
        let s = style(for: kind)
        guard s.hasCustomBackground, let url = imageURL(for: kind),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    /// 压缩并保存自定义背景图，防止 WidgetKit 扩展超内存上限
    @discardableResult
    static func saveBackgroundImage(data: Data, for kind: WtsWidgetKind) -> Bool {
        guard let raw = UIImage(data: data) else { return false }
        return saveBackgroundUIImage(raw, for: kind)
    }

    /// 保存已裁切好的背景图（已按对应小组件宽高比裁切），直接压缩写入 App Group
    @discardableResult
    static func saveBackgroundUIImage(_ image: UIImage, for kind: WtsWidgetKind) -> Bool {
        guard let url = imageURL(for: kind) else { return false }
        let maxSide: CGFloat = (kind == .kcbMedium || kind == .showerMulti) ? 720 : 540
        let scale = min(1.0, maxSide / max(image.size.width, image.size.height, 1))
        let targetSize = CGSize(
            width: max(1, (image.size.width * scale).rounded()),
            height: max(1, (image.size.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return false }
        do {
            try jpeg.write(to: url, options: .atomic)
            var all = loadAll()
            var current = all[kind.rawValue] ?? WidgetCustomStyle()
            current.hasCustomBackground = true
            all[kind.rawValue] = current
            saveAll(all)
            WidgetCenter.shared.reloadTimelines(ofKind: kind.rawValue)
            return true
        } catch {
            return false
        }
    }

    static func clearBackground(for kind: WtsWidgetKind) {
        if let url = imageURL(for: kind) {
            try? FileManager.default.removeItem(at: url)
        }
        var all = loadAll()
        var current = all[kind.rawValue] ?? WidgetCustomStyle()
        current.hasCustomBackground = false
        all[kind.rawValue] = current
        saveAll(all)
        WidgetCenter.shared.reloadTimelines(ofKind: kind.rawValue)
    }

    static func setTextColorHex(_ hex: String?, for kind: WtsWidgetKind) {
        var all = loadAll()
        var current = all[kind.rawValue] ?? WidgetCustomStyle()
        current.textColorHex = hex
        all[kind.rawValue] = current
        saveAll(all)
        WidgetCenter.shared.reloadTimelines(ofKind: kind.rawValue)
    }

    static func reset(for kind: WtsWidgetKind) {
        if let url = imageURL(for: kind) {
            try? FileManager.default.removeItem(at: url)
        }
        var all = loadAll()
        all.removeValue(forKey: kind.rawValue)
        saveAll(all)
        WidgetCenter.shared.reloadTimelines(ofKind: kind.rawValue)
    }

    static func color(fromHex hex: String?) -> Color? {
        guard var raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasPrefix("#") { raw.removeFirst() }
        guard raw.count == 6, let value = UInt32(raw, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    static func hex(from color: Color) -> String? {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}

struct WidgetCustomBackgroundView<Fallback: View>: View {
    let kind: WtsWidgetKind
    @ViewBuilder let fallback: () -> Fallback

    var body: some View {
        if let img = WidgetStyleStore.backgroundImage(for: kind) {
            GeometryReader { geo in
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
        } else {
            fallback()
        }
    }
}
