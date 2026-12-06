import Foundation
import Security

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

struct CourseWidgetSnapshot: Codable {
    /// 第一周周一（timeIntervalSince1970）
    let firstMonday: Double
    let mode: Int
    let slots: [CourseWidgetSlot]

    static var preview: CourseWidgetSnapshot {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekday = calendar.component(.weekday, from: today)
        let isoDay = (weekday + 5) % 7 + 1
        let monday = calendar.date(byAdding: .day, value: -(isoDay - 1), to: today) ?? today
        return CourseWidgetSnapshot(
            firstMonday: monday.timeIntervalSince1970,
            mode: 0,
            slots: [CourseWidgetSlot(name: "计算机科学", room: "东 101", teacher: "张三风",
                                     day: isoDay, startPeriod: 1, endPeriod: 2, weeks: [1])]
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
    func items(on date: Date) -> [CourseItem] {
        let calendar = Calendar.current
        let base = calendar.startOfDay(for: Date(timeIntervalSince1970: firstMonday))
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: base, to: day).day ?? 0
        let week = Int(floor(Double(days) / 7.0)) + 1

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
