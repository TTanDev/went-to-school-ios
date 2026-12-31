import Foundation
import SwiftUI
import WidgetKit

/// 手动刷新课表的结果
enum RefreshOutcome {
    case skipped
    case failed
    case success(TimetableDiff?)
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var timetable: Timetable?
    @Published private(set) var grades: AcademicGrades?
    @Published private(set) var exams: ExamSchedule?
    @Published private(set) var periods: [PeriodTime]
    @Published private(set) var widgetMode: Int
    @Published private(set) var appearance: AppAppearance
    @Published private(set) var username: String?
    @Published private(set) var courseCustomizations: [String: CourseCustomization]

    @Published private(set) var busy = false
    @Published private(set) var silentRefreshing = false
    @Published private(set) var gradesBusy = false
    @Published private(set) var examsBusy = false
    @Published var errorMessage: String?
    @Published var gradesError: String?
    @Published var examsError: String?

    @Published private(set) var silentRefreshEnabled: Bool
    @Published private(set) var unreadDiff: TimetableDiff

    private let store = Store.shared
    /// 常驻会话对象：课表与成绩共用同一条教务登录态
    private let client = JwxtClient()
    private var historyTermsCache: [JwxtDropOption]?
    private var historyTimetableCache: [String: HistoryTimetable] = [:]

    static let widgetModeLabels = ["智能切换", "只显示下一节", "今日全部课程"]

    init() {
        historyTermsCache = store.historyTerms()
        historyTimetableCache = store.historyTimetables()
        let saved = store.timetable()
        let baseline = store.readBaseline()
        let periodList = PeriodTime.default
        timetable = saved
        grades = store.grades()
        exams = store.exams()
        periods = periodList
        widgetMode = store.widgetMode()
        appearance = store.appearance()
        username = store.username
        courseCustomizations = CourseCustomizationStore.load()
        silentRefreshEnabled = store.silentRefreshEnabled
        unreadDiff = saved.map { saved in
            TimetableDiff.compare(baseline, saved) { index in
                guard index >= 1, index <= periodList.count else { return nil }
                return periodList[index - 1]
            }
        } ?? .empty
        if saved != nil { syncWidgetSnapshot() }
    }

    var hasCredential: Bool { (username ?? "").isEmpty == false }

    var hasFirstMondayOverride: Bool {
        guard let timetable else { return false }
        return store.firstMondayOverride(for: timetable.term) != nil
    }

    var autoFirstMonday: Date? {
        guard let timetable else { return nil }
        return defaultFirstMonday(xn: timetable.xn ?? "", xq: timetable.xq ?? "0")
    }

    var isRefreshing: Bool { busy || silentRefreshing }

    var currentWeek: Int {
        guard let timetable else { return 1 }
        return min(max(timetable.weekOf(Date()), 1), timetable.totalWeeks)
    }

    // MARK: - 登录 / 刷新课表

    func login(user: String, pass: String) async throws {
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            let result = try await fetch(user: user, pass: pass)
            store.saveCredential(user: user, pass: pass)
            username = user
            timetable = result
            store.save(result)
            store.saveReadBaseline(result)
            unreadDiff = TimetableDiff.compare(result, result) { period($0) }
            historyTermsCache = nil
            historyTimetableCache.removeAll()
            store.clearHistoryTimetables()
            syncWidgetSnapshot()
            AppLog.shared.i("教务登录成功，课表共 \(result.slots.count) 条")
        } catch {
            errorMessage = error.localizedDescription
            AppLog.shared.e("教务登录失败：\(error.localizedDescription)")
            throw error
        }
    }

    func refresh() async -> RefreshOutcome {
        guard let user = store.username, let pass = store.password else {
            errorMessage = "请先登录教务账号"
            return .failed
        }
        guard !silentRefreshing, !busy else { return .skipped }
        let baseline = store.readBaseline()
        busy = true
        defer { busy = false }
        do {
            let result = try await fetch(user: user, pass: pass)
            username = user
            timetable = result
            store.save(result)
            store.ensureReadBaseline(result)
            errorMessage = nil

            let diff = TimetableDiff.compare(baseline, result) { period($0) }
            syncWidgetSnapshot()
            unreadDiff = TimetableDiff.compare(baseline, result) { period($0) }
            AppLog.shared.i("课表刷新完成：\(result.slots.count) 条，变化 \(diff.changes.count) 处")
            return .success(diff)
        } catch {
            errorMessage = error.localizedDescription
            AppLog.shared.e("课表刷新失败：\(error.localizedDescription)")
            return .failed
        }
    }

    // MARK: - 学业成绩

    @discardableResult
    func refreshGrades() async -> Bool {
        guard let user = store.username, let pass = store.password else {
            gradesError = "请先在「我的」页登录教务账号"
            return false
        }
        guard !gradesBusy else { return false }
        gradesBusy = true
        gradesError = nil
        defer { gradesBusy = false }
        do {
            let fetched = try await client.fetchGrades(username: user, password: pass)
            grades = fetched
            store.save(fetched)
            AppLog.shared.i("学业成绩刷新完成：\(fetched.terms.count) 个学期，\(fetched.allCourses.count) 门课程")
            return true
        } catch {
            gradesError = error.localizedDescription
            AppLog.shared.e("学业成绩刷新失败：\(error.localizedDescription)")
            return false
        }
    }

    // MARK: - 查空教室

    func loadEmptyClassroomTerms() async throws -> [JwxtDropOption] {
        guard let user = store.username, let pass = store.password else {
            throw JwxtError.message("请先登录教务账号")
        }
        return try await client.fetchEmptyClassroomTerms(username: user, password: pass)
    }

    func loadEmptyClassroomCampuses() async throws -> [JwxtDropOption] {
        guard let user = store.username, let pass = store.password else {
            throw JwxtError.message("请先登录教务账号")
        }
        return try await client.fetchEmptyClassroomCampuses(username: user, password: pass)
    }

    func loadEmptyClassroomBuildings(campusCode: String) async throws -> [JwxtDropOption] {
        guard let user = store.username, let pass = store.password else {
            throw JwxtError.message("请先登录教务账号")
        }
        return try await client.fetchEmptyClassroomBuildings(
            username: user,
            password: pass,
            campusCode: campusCode
        )
    }

    func loadEmptyClassroomRooms(campusCode: String, buildingCode: String) async throws -> [JwxtDropOption] {
        guard let user = store.username, let pass = store.password else {
            throw JwxtError.message("请先登录教务账号")
        }
        return try await client.fetchEmptyClassroomRooms(
            username: user,
            password: pass,
            campusCode: campusCode,
            buildingCode: buildingCode
        )
    }

    func loadEmptyClassroomSchedule(
        termCode: String,
        campusCode: String,
        buildingCode: String,
        roomCode: String
    ) async throws -> EmptyClassroomRoom {
        guard let user = store.username, let pass = store.password else {
            throw JwxtError.message("请先登录教务账号")
        }
        return try await client.fetchEmptyClassroomSchedule(
            username: user,
            password: pass,
            termCode: termCode,
            campusCode: campusCode,
            buildingCode: buildingCode,
            roomCode: roomCode
        )
    }

    // MARK: - 历史课表

    func loadHistoryTerms() async throws -> [JwxtDropOption] {
        if let cached = historyTermsCache { return cached }
        guard let user = store.username, let pass = store.password else {
            throw JwxtError.message("请先登录教务账号")
        }
        let terms = try await client.fetchHistoryTerms(username: user, password: pass)
        historyTermsCache = terms
        store.save(historyTerms: terms)
        return terms
    }

    func loadHistoryTimetable(for term: JwxtDropOption) async throws -> HistoryTimetable {
        if let cached = historyTimetableCache[term.code] { return cached }
        guard let user = store.username, let pass = store.password else {
            throw JwxtError.message("请先登录教务账号")
        }
        let result = try await client.fetchHistoryTimetable(
            username: user,
            password: pass,
            termCode: term.code,
            termName: term.name
        )
        historyTimetableCache[term.code] = result
        store.save(historyTimetable: result)
        return result
    }

    // MARK: - 考试安排

    @discardableResult
    func refreshExams(termCode: String? = nil) async -> Bool {
        guard let user = store.username, let pass = store.password else {
            examsError = "请先在「我的」页登录教务账号"
            return false
        }
        guard !examsBusy else { return false }
        examsBusy = true
        examsError = nil
        defer { examsBusy = false }
        do {
            let result = try await client.fetchExams(username: user, password: pass, termCode: termCode)
            var mergedTerms = exams?.terms ?? []
            if let fetchedTerm = result.term {
                mergedTerms.removeAll { $0.xnxq == fetchedTerm.xnxq }
                mergedTerms.append(fetchedTerm)
                mergedTerms.sort { $0.xnxq > $1.xnxq }
            }
            let updated = ExamSchedule(
                availableTerms: result.availableTerms,
                terms: mergedTerms,
                updatedAt: Date()
            )
            exams = updated
            store.save(updated)
            let count = result.term?.allEntriesSorted.count ?? 0
            AppLog.shared.i("考试安排刷新完成：学期 \(result.term?.termName ?? "无")，共 \(count) 门")
            return true
        } catch {
            examsError = error.localizedDescription
            AppLog.shared.e("考试安排刷新失败：\(error.localizedDescription)")
            return false
        }
    }

    func logout() {
        client.resetSession()
        store.clearCredential()
        store.clearTimetable()
        store.clearGrades()
        store.clearExams()
        store.clearWidgetSnapshot()
        username = nil
        timetable = nil
        grades = nil
        exams = nil
        errorMessage = nil
        gradesError = nil
        examsError = nil
        unreadDiff = .empty
        historyTermsCache = nil
        historyTimetableCache.removeAll()
        store.clearHistoryTimetables()
        WidgetCenter.shared.reloadAllTimelines()
        AppLog.shared.i("已退出教务账号")
    }

    // MARK: - 静默刷新与未读变化

    func silentRefresh() async {
        guard silentRefreshEnabled,
              let user = store.username, let pass = store.password else { return }
        guard !busy, !silentRefreshing else { return }
        silentRefreshing = true
        defer { silentRefreshing = false }
        do {
            let result = try await fetch(user: user, pass: pass)
            username = user
            timetable = result
            store.save(result)
            store.ensureReadBaseline(result)
            errorMessage = nil
            unreadDiff = TimetableDiff.compare(store.readBaseline(), result) { period($0) }
            syncWidgetSnapshot()
        } catch {
            // 后台静默刷新失败不打扰用户
        }
    }

    func markChangesRead() {
        guard let timetable else { return }
        store.saveReadBaseline(timetable)
        unreadDiff = TimetableDiff.compare(timetable, timetable) { period($0) }
    }

    func update(silentRefreshEnabled enabled: Bool) {
        self.silentRefreshEnabled = enabled
        store.save(silentRefreshEnabled: enabled)
    }

    // MARK: - 设置

    func update(appearance: AppAppearance) {
        self.appearance = appearance
        store.save(appearance: appearance)
    }

    func update(widgetMode: Int) {
        self.widgetMode = widgetMode
        store.save(widgetMode: widgetMode)
        syncWidgetSnapshot()
    }

    // MARK: - 学期校准

    func update(firstMonday date: Date) {
        guard var table = timetable else { return }
        let monday = mondayOfWeek(containing: date)
        guard monday != table.firstMonday else { return }
        table.firstMonday = monday
        timetable = table
        store.save(table)
        store.save(firstMondayOverride: monday, for: table.term)
        syncWidgetSnapshot()
    }

    func resetFirstMonday() {
        guard var table = timetable else { return }
        table.firstMonday = defaultFirstMonday(xn: table.xn ?? "", xq: table.xq ?? "0")
        timetable = table
        store.save(table)
        store.clearFirstMondayOverride()
        syncWidgetSnapshot()
    }

    func period(_ index: Int) -> PeriodTime? {
        guard index >= 1, index <= periods.count else { return nil }
        return periods[index - 1]
    }

    // MARK: - 课程外观自定义

    func customization(for courseName: String) -> CourseCustomization {
        courseCustomizations[courseName] ?? CourseCustomization()
    }

    func setCourseColorHex(_ hex: String?, for courseName: String) {
        var item = customization(for: courseName)
        item.colorHex = hex
        applyCourseCustomization(item, for: courseName, syncWidget: false)
    }

    func setCourseAliases(displayName: String, roomAliases: [String: String], for courseName: String) {
        var item = customization(for: courseName)
        let d = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        var normalized: [String: String] = [:]
        for (room, alias) in roomAliases {
            let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                normalized[room] = trimmed
            }
        }
        item.displayName = d.isEmpty ? nil : d
        item.roomAliases = normalized.isEmpty ? nil : normalized
        item.roomName = nil
        applyCourseCustomization(item, for: courseName, syncWidget: true)
    }

    func resetCourseColor(for courseName: String) {
        setCourseColorHex(nil, for: courseName)
    }

    private func applyCourseCustomization(_ item: CourseCustomization, for courseName: String, syncWidget: Bool) {
        var map = courseCustomizations
        if item.isCustomized {
            map[courseName] = item
        } else {
            map.removeValue(forKey: courseName)
        }
        guard map != courseCustomizations else { return }
        courseCustomizations = map
        CourseCustomizationStore.save(map)
        if syncWidget { syncWidgetSnapshot() }
    }

    // MARK: - 小组件快照

    func syncWidgetSnapshot() {
        guard let timetable else { return }
        let snapshot = CourseWidgetSnapshot(
            firstMonday: timetable.firstMonday.timeIntervalSince1970,
            mode: widgetMode,
            totalWeeks: timetable.totalWeeks,
            slots: timetable.slots.map {
                let custom = courseCustomizations[$0.name]
                return CourseWidgetSlot(
                    name: custom?.displayName ?? $0.name,
                    room: custom?.resolvedRoomAlias(for: $0.room) ?? $0.room,
                    teacher: $0.teacher,
                    day: $0.day,
                    startPeriod: $0.startPeriod,
                    endPeriod: $0.endPeriod,
                    weeks: $0.weeks
                )
            }
        )
        if let data = try? JSONEncoder().encode(snapshot),
           let json = String(data: data, encoding: .utf8) {
            store.saveWidgetSnapshot(json)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: - 抓取

    private func fetch(user: String, pass: String) async throws -> Timetable {
        let result = try await client.fetch(username: user, password: pass)
        let sameStudent = (timetable?.studentNo == result.studentNo)
        return Timetable(
            term: result.term,
            studentName: result.studentName,
            studentNo: result.studentNo,
            className: result.className,
            firstMonday: store.firstMondayOverride(for: result.term)
                ?? defaultFirstMonday(xn: result.xn, xq: result.xq),
            slots: result.slots,
            updatedAt: Date(),
            xn: result.xn,
            xq: result.xq,
            enrollmentDate: result.enrollmentDate ?? (sameStudent ? timetable?.enrollmentDate : nil),
            gender: result.gender ?? (sameStudent ? timetable?.gender : nil),
            birthday: result.birthday ?? (sameStudent ? timetable?.birthday : nil)
        )
    }
}
