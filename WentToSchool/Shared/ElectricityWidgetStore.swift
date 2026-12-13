import Foundation

/// 宿舍电量单次查询读数（主 App 与小组件共享）。
struct ElectricityReading: Codable, Equatable, Sendable {
    let roomNo: String
    let roomDisplayName: String
    let unitTitle: String
    let remainingText: String
    let updatedAt: Date
    let value: Double?

    init(
        roomNo: String,
        roomDisplayName: String,
        unitTitle: String,
        remainingText: String,
        updatedAt: Date,
        value: Double? = nil
    ) {
        self.roomNo = roomNo
        self.roomDisplayName = roomDisplayName
        self.unitTitle = unitTitle
        self.remainingText = remainingText
        self.updatedAt = updatedAt
        self.value = value
    }

    /// 数值优先用接口给的值；登录查询只有「62.81度」这类文本时从文本里解析
    var numericValue: Double? {
        if let value { return value }
        guard let range = remainingText.range(of: "-?\\d+(?:\\.\\d+)?", options: .regularExpression) else {
            return nil
        }
        return Double(remainingText[range])
    }
}

/// 单条电费余额历史记录（按宿舍号隔离持久化，不随退出登录或切换查询模式清空）。
struct ElectricityHistoryPoint: Codable, Equatable, Identifiable, Sendable {
    let value: Double
    let recordedAt: Date
    var id: TimeInterval { recordedAt.timeIntervalSince1970 }
}

/// 小组件后台拉取的待合并记录（供主 App 启动/回前台时并入按宿舍号隔离的历史折线图）。
struct PendingWidgetElectricityRecord: Codable, Equatable, Sendable {
    let roomNo: String
    let value: Double
    let recordedAt: Date
}

/// 主 App 与电费小组件之间的 App Group 共享快照。
struct ElectricityWidgetSnapshot: Codable, Equatable, Sendable {
    var queryMode: String // "login" | "publicQuery"
    var roomNo: String
    var remainingText: String?
    var value: Double?
    var previousValue: Double?
    var updatedAt: Date?
    var publicBaseURL: String?
    var quotaCooldownUntil: Date?
    var errorMessage: String?

    var isPublicMode: Bool { queryMode == "publicQuery" }

    var deltaText: String? {
        guard let cur = value, let prev = previousValue else { return nil }
        let diff = cur - prev
        if diff > 0.005 { return String(format: "+%.2f度", diff) }
        if diff < -0.005 { return String(format: "-%.2f度", -diff) }
        return "±0.00度"
    }

    static let empty = ElectricityWidgetSnapshot(
        queryMode: "login",
        roomNo: "",
        remainingText: nil,
        value: nil,
        previousValue: nil,
        updatedAt: nil,
        publicBaseURL: nil,
        quotaCooldownUntil: nil,
        errorMessage: nil
    )

    static let preview = ElectricityWidgetSnapshot(
        queryMode: "publicQuery",
        roomNo: "1-101",
        remainingText: "68.50度",
        value: 68.50,
        previousValue: 70.65,
        updatedAt: Date(),
        publicBaseURL: nil,
        quotaCooldownUntil: nil,
        errorMessage: nil
    )
}

enum ElectricityWidgetStore {
    static let suiteName = "group.com.hualala.wenttoschool"
    private static let snapshotKey = "wts_ecard_widget_snapshot_v1"
    private static let pendingRecordsKey = "wts_ecard_widget_pending_records_v1"
    private static let inFlightUntilKey = "wts_ecard_in_flight_until_v1"
    private static let inFlightRoomKey = "wts_ecard_in_flight_room_v1"

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    /// 跨进程（主 App ↔ 小组件）竞态租约：同一宿舍若正在刷新（25 秒租约内），另一侧静默刷新直接跳过。
    static func isRefreshInFlight(for room: String, now: Date = Date()) -> Bool {
        let key = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty,
              let inFlightRoom = defaults?.string(forKey: inFlightRoomKey),
              inFlightRoom == key,
              let until = defaults?.object(forKey: inFlightUntilKey) as? Date else {
            return false
        }
        return until > now
    }

    static func beginRefreshLease(for room: String, duration: TimeInterval = 25) {
        let key = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        defaults?.set(key, forKey: inFlightRoomKey)
        defaults?.set(Date().addingTimeInterval(duration), forKey: inFlightUntilKey)
    }

    static func endRefreshLease() {
        defaults?.removeObject(forKey: inFlightUntilKey)
        defaults?.removeObject(forKey: inFlightRoomKey)
    }

    static func read() -> ElectricityWidgetSnapshot {
        guard let data = defaults?.data(forKey: snapshotKey),
              let snap = try? JSONDecoder().decode(ElectricityWidgetSnapshot.self, from: data) else {
            return .empty
        }
        return snap
    }

    static func write(_ snapshot: ElectricityWidgetSnapshot) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults?.set(data, forKey: snapshotKey)
        }
    }

    static func appendPendingRecord(roomNo: String, value: Double, recordedAt: Date) {
        let key = roomNo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, value.isFinite else { return }
        var list = readPendingRecords()
        list.append(PendingWidgetElectricityRecord(roomNo: key, value: value, recordedAt: recordedAt))
        if list.count > 60 {
            list = Array(list.suffix(60))
        }
        if let data = try? JSONEncoder().encode(list) {
            defaults?.set(data, forKey: pendingRecordsKey)
        }
    }

    static func readPendingRecords() -> [PendingWidgetElectricityRecord] {
        guard let data = defaults?.data(forKey: pendingRecordsKey),
              let list = try? JSONDecoder().decode([PendingWidgetElectricityRecord].self, from: data) else {
            return []
        }
        return list
    }

    static func consumePendingRecords() -> [PendingWidgetElectricityRecord] {
        let list = readPendingRecords()
        if !list.isEmpty {
            defaults?.removeObject(forKey: pendingRecordsKey)
        }
        return list
    }

    /// 计算下一个 6 小时整点边界：00:00 / 06:00 / 12:00 / 18:00（至次日 00:00）。
    static func nextSixHourBoundary(after now: Date = Date()) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let hour = cal.component(.hour, from: now)
        let nextBucketHour = ((hour / 6) + 1) * 6
        let startOfDay = cal.startOfDay(for: now)
        if nextBucketHour < 24 {
            return cal.date(bySettingHour: nextBucketHour, minute: 0, second: 0, of: startOfDay)
                ?? now.addingTimeInterval(6 * 3600)
        } else {
            return cal.date(byAdding: .day, value: 1, to: startOfDay)
                ?? now.addingTimeInterval(6 * 3600)
        }
    }
}
