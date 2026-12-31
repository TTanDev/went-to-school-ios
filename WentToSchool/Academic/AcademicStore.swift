import Foundation

/// 教务本地存储：课表、成绩与偏好在 UserDefaults，账号密码和小组件快照在钥匙串
final class Store {
    static let shared = Store()

    private let defaults = UserDefaults.standard
    private let keyTable = "wts_timetable_v1"
    private let keyBaseline = "wts_timetable_read_baseline"
    private let keyGrades = "wts_grades_v1"
    private let keyExams = "wts_exams_v1"
    private let keyHistoryTerms = "wts_history_terms_v1"
    private let keyHistoryTimetables = "wts_history_timetables_v1"
    private let keySilent = "wts_silent_refresh_enabled"
    private let keyMode = "wts_course_widget_mode"
    private let keyAppearance = "wts_appearance"
    private let keyFirstMonday = "wts_semester_first_monday"
    private let keyFirstMondayTerm = "wts_semester_first_monday_term"
    private let keyUser = "jwxt_user"
    private let keyPass = "jwxt_pass"
    private let keyRememberedUser = "jwxt_remembered_user"
    private let keyRememberedPass = "jwxt_remembered_pass"

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private init() {
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    // MARK: 课表

    func timetable() -> Timetable? {
        guard let data = defaults.data(forKey: keyTable) else { return nil }
        return try? decoder.decode(Timetable.self, from: data)
    }

    func save(_ timetable: Timetable) {
        if let data = try? encoder.encode(timetable) {
            defaults.set(data, forKey: keyTable)
        }
    }

    func clearTimetable() {
        defaults.removeObject(forKey: keyTable)
        defaults.removeObject(forKey: keyBaseline)
    }

    // MARK: 学业成绩

    func grades() -> AcademicGrades? {
        guard let data = defaults.data(forKey: keyGrades) else { return nil }
        return try? decoder.decode(AcademicGrades.self, from: data)
    }

    func save(_ grades: AcademicGrades) {
        if let data = try? encoder.encode(grades) {
            defaults.set(data, forKey: keyGrades)
        }
    }

    func clearGrades() {
        defaults.removeObject(forKey: keyGrades)
    }

    // MARK: 考试安排

    func exams() -> ExamSchedule? {
        guard let data = defaults.data(forKey: keyExams) else { return nil }
        return try? decoder.decode(ExamSchedule.self, from: data)
    }

    func save(_ exams: ExamSchedule) {
        if let data = try? encoder.encode(exams) {
            defaults.set(data, forKey: keyExams)
        }
    }

    func clearExams() {
        defaults.removeObject(forKey: keyExams)
    }

    // MARK: 历史课表（登录期间持久保留，退出登录 / 重新登录时清理）

    func historyTerms() -> [JwxtDropOption]? {
        guard let data = defaults.data(forKey: keyHistoryTerms) else { return nil }
        return try? decoder.decode([JwxtDropOption].self, from: data)
    }

    func save(historyTerms: [JwxtDropOption]) {
        if let data = try? encoder.encode(historyTerms) {
            defaults.set(data, forKey: keyHistoryTerms)
        }
    }

    func historyTimetables() -> [String: HistoryTimetable] {
        guard let data = defaults.data(forKey: keyHistoryTimetables) else { return [:] }
        return (try? decoder.decode([String: HistoryTimetable].self, from: data)) ?? [:]
    }

    func save(historyTimetable: HistoryTimetable) {
        var map = historyTimetables()
        map[historyTimetable.termCode] = historyTimetable
        if let data = try? encoder.encode(map) {
            defaults.set(data, forKey: keyHistoryTimetables)
        }
    }

    func clearHistoryTimetables() {
        defaults.removeObject(forKey: keyHistoryTerms)
        defaults.removeObject(forKey: keyHistoryTimetables)
    }

    // MARK: 已读基线 / 静默刷新

    func readBaseline() -> Timetable? {
        guard let data = defaults.data(forKey: keyBaseline) else { return nil }
        return try? decoder.decode(Timetable.self, from: data)
    }

    func saveReadBaseline(_ timetable: Timetable) {
        if let data = try? encoder.encode(timetable) {
            defaults.set(data, forKey: keyBaseline)
        }
    }

    func ensureReadBaseline(_ timetable: Timetable) {
        if defaults.data(forKey: keyBaseline) == nil {
            saveReadBaseline(timetable)
        }
    }

    /// 「打开时静默刷新 · 教务课程表」开关，默认开启
    var silentRefreshEnabled: Bool { defaults.object(forKey: keySilent) as? Bool ?? true }

    func save(silentRefreshEnabled: Bool) {
        defaults.set(silentRefreshEnabled, forKey: keySilent)
    }

    // MARK: 学期锚点

    func firstMondayOverride(for term: String) -> Date? {
        guard defaults.string(forKey: keyFirstMondayTerm) == term else { return nil }
        return defaults.object(forKey: keyFirstMonday) as? Date
    }

    func save(firstMondayOverride date: Date, for term: String) {
        defaults.set(date, forKey: keyFirstMonday)
        defaults.set(term, forKey: keyFirstMondayTerm)
    }

    func clearFirstMondayOverride() {
        defaults.removeObject(forKey: keyFirstMonday)
        defaults.removeObject(forKey: keyFirstMondayTerm)
    }

    // MARK: 小组件与外观

    func widgetMode() -> Int { defaults.integer(forKey: keyMode) }

    func appearance() -> AppAppearance {
        AppAppearance(rawValue: defaults.integer(forKey: keyAppearance)) ?? .system
    }

    func save(appearance: AppAppearance) {
        defaults.set(appearance.rawValue, forKey: keyAppearance)
    }

    func save(widgetMode: Int) { defaults.set(widgetMode, forKey: keyMode) }

    // MARK: 教务账号

    var username: String? { CourseSharedKeychain.load(account: keyUser) }
    var password: String? { CourseSharedKeychain.load(account: keyPass) }

    func saveCredential(user: String, pass: String) {
        CourseSharedKeychain.save(user, account: keyUser)
        CourseSharedKeychain.save(pass, account: keyPass)
    }

    func clearCredential() {
        CourseSharedKeychain.delete(account: keyUser)
        CourseSharedKeychain.delete(account: keyPass)
    }

    // MARK: 教务记住密码（独立于当前登录态，退出登录后仍可回填）

    var rememberedCredential: (user: String, pass: String)? {
        guard let user = CourseSharedKeychain.load(account: keyRememberedUser), !user.isEmpty,
              let pass = CourseSharedKeychain.load(account: keyRememberedPass), !pass.isEmpty else {
            return nil
        }
        return (user, pass)
    }

    func saveRememberedCredential(user: String, pass: String) {
        CourseSharedKeychain.save(user, account: keyRememberedUser)
        CourseSharedKeychain.save(pass, account: keyRememberedPass)
    }

    func clearRememberedCredential() {
        CourseSharedKeychain.delete(account: keyRememberedUser)
        CourseSharedKeychain.delete(account: keyRememberedPass)
    }

    // MARK: 课表小组件快照

    func saveWidgetSnapshot(_ json: String) {
        CourseSharedKeychain.save(json, account: CourseSharedKeychain.snapshotAccount,
                                  group: CourseSharedKeychain.group)
    }

    func clearWidgetSnapshot() {
        CourseSharedKeychain.delete(account: CourseSharedKeychain.snapshotAccount,
                                    group: CourseSharedKeychain.group)
    }
}
