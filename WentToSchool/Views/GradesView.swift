import SwiftUI

struct GradesView: View {
    @EnvironmentObject private var model: AppModel

    @State private var selectedTerm: String = "全部"
    @State private var selectedCategory: CategoryFilter = .all
    @State private var sortMode: SortMode = .defaultOrder
    @State private var onlyFailed = false
    @State private var searchText = ""
    @State private var selectedCourse: GradeCourse?
    @State private var detailDetent: PresentationDetent = .medium
    @State private var showLogin = false

    enum CategoryFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case publicCourse = "公共课"
        case majorCourse = "专业课"
        case required = "必修"
        case elective = "选修"

        var id: String { rawValue }
    }

    enum SortMode: String, CaseIterable, Identifiable {
        case defaultOrder = "默认顺序"
        case scoreDesc = "成绩从高到低"
        case scoreAsc = "成绩从低到高"
        case creditDesc = "学分从高到低"

        var id: String { rawValue }
    }

    private var termOptions: [String] {
        guard let grades = model.grades else { return ["全部"] }
        return ["全部"] + grades.terms.reversed().map(\.name)
    }

    private var filteredTerms: [GradeTerm] {
        guard let grades = model.grades else { return [] }
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        let baseTerms: [GradeTerm] = selectedTerm == "全部"
            ? Array(grades.terms.reversed())
            : grades.terms.filter { $0.name == selectedTerm }

        return baseTerms.compactMap { term in
            var list = term.courses.filter { course in
                if onlyFailed && course.isPassing { return false }
                switch selectedCategory {
                case .all: break
                case .publicCourse:
                    if !course.category.contains("公共") { return false }
                case .majorCourse:
                    if !course.category.contains("专业") { return false }
                case .required:
                    if !course.category.contains("必修") { return false }
                case .elective:
                    if !course.category.contains("选修") && !course.category.contains("限选") && !course.category.contains("任选") {
                        return false
                    }
                }
                if !keyword.isEmpty {
                    let hitName = course.name.localizedCaseInsensitiveContains(keyword)
                    let hitCode = course.code.localizedCaseInsensitiveContains(keyword)
                    let hitCat = course.category.localizedCaseInsensitiveContains(keyword)
                    if !hitName && !hitCode && !hitCat { return false }
                }
                return true
            }

            switch sortMode {
            case .defaultOrder:
                break
            case .scoreDesc:
                list.sort { ($0.scoreValue ?? -1) > ($1.scoreValue ?? -1) }
            case .scoreAsc:
                list.sort { ($0.scoreValue ?? 999) < ($1.scoreValue ?? 999) }
            case .creditDesc:
                list.sort { $0.credit > $1.credit }
            }

            guard !list.isEmpty else { return nil }
            return GradeTerm(name: term.name, courses: list, summary: term.summary)
        }
    }

    var body: some View {
        Group {
            if !model.hasCredential && model.grades == nil {
                notLoggedInView
            } else if let grades = model.grades {
                gradesList(grades)
            } else if model.gradesBusy {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在从教务系统获取学业成绩…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyGradesView
            }
        }
        .navigationTitle("学业成绩")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if model.hasCredential {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("排序方式", selection: $sortMode) {
                            ForEach(SortMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        Divider()
                        Toggle("只看不及格", isOn: $onlyFailed)
                    } label: {
                        Image(systemName: (onlyFailed || sortMode != .defaultOrder)
                              ? "line.3.horizontal.decrease.circle.fill"
                              : "line.3.horizontal.decrease.circle")
                    }

                    Button {
                        Task { await model.refreshGrades(); AppToastCenter.shared.show("学业成绩已刷新") }
                    } label: {
                        if model.gradesBusy {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(model.gradesBusy)
                }
            }
        }
        .sheet(item: $selectedCourse, onDismiss: { detailDetent = .medium }) { course in
            GradeCourseDetailSheet(course: course)
                .id(course.id)
                .presentationDetents([.medium, .large], selection: $detailDetent)
                .presentationDragIndicator(.visible)
                .onAppear { detailDetent = .medium }
        }
        .sheet(isPresented: $showLogin) {
            JwxtLoginView()
        }
        .task {
            if model.hasCredential && model.grades == nil && !model.gradesBusy {
                await model.refreshGrades()
            }
        }
    }

    private func gradesList(_ grades: AcademicGrades) -> some View {
        List {
            if let error = model.gradesError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            if let summary = grades.primarySummary {
                summarySection(summary, updatedAt: grades.updatedAt)
            }

            filterSection

            if filteredTerms.isEmpty {
                Section {
                    Text("当前筛选条件下没有课程成绩")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 16)
                }
            } else {
                ForEach(filteredTerms) { term in
                    Section {
                        ForEach(term.courses) { course in
                            Button {
                                selectedCourse = course
                            } label: {
                                courseRow(course)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Text(term.name)
                            Spacer()
                            Text("\(term.courses.count) 门")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $searchText, prompt: "搜索课程名、代码或类别")
        .refreshable {
            await model.refreshGrades()
            AppToastCenter.shared.show("学业成绩已刷新")
        }
    }

    private func summarySection(_ summary: GradeSummary, updatedAt: Date) -> some View {
        Section {
            HStack(spacing: 0) {
                summaryMetric(title: "平均学分绩点", value: String(format: "%.2f", summary.gpa), accent: true)
                Divider().frame(height: 36)
                summaryMetric(title: "加权平均", value: String(format: "%.2f", summary.weighted))
                Divider().frame(height: 36)
                summaryMetric(title: "已获学分", value: formatNumber(summary.earnedCredits))
                Divider().frame(height: 36)
                summaryMetric(title: "课程数", value: "\(summary.totalCourses)")
            }
            .padding(.vertical, 6)
        } header: {
            Text("学业总览")
        } footer: {
            Text("数据来自教务系统官方「合计」统计 · 更新于 \(updatedAt.formatted(.dateTime.month().day().hour().minute()))")
        }
    }

    private func summaryMetric(title: String, value: String, accent: Bool = false) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(accent ? Color.accentColor : Color.primary)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var filterSection: some View {
        Section {
            if termOptions.count > 2 {
                Picker("学期", selection: $selectedTerm) {
                    ForEach(termOptions, id: \.self) { term in
                        Text(term).tag(term)
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CategoryFilter.allCases) { cat in
                        Button {
                            selectedCategory = cat
                        } label: {
                            Text(cat.rawValue)
                                .font(.caption.weight(selectedCategory == cat ? .semibold : .regular))
                                .foregroundStyle(selectedCategory == cat ? Color.white : Color.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(selectedCategory == cat
                                                   ? Color.accentColor
                                                   : Color(.secondarySystemFill))
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        onlyFailed.toggle()
                    } label: {
                        Text("不及格")
                            .font(.caption.weight(onlyFailed ? .semibold : .regular))
                            .foregroundStyle(onlyFailed ? Color.white : Color.red)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(onlyFailed ? Color.red : Color.red.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        }
    }

    private func courseRow(_ course: GradeCourse) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(course.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if !course.category.isEmpty {
                        Text(course.category)
                    }
                    Text("·")
                    Text("\(formatNumber(course.credit)) 学分")
                    if course.gpa > 0 {
                        Text("·")
                        Text(String(format: "绩点 %.1f", course.gpa))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(course.displayScore)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(scoreColor(for: course))
                if !course.examType.isEmpty {
                    Text(course.examType)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func scoreColor(for course: GradeCourse) -> Color {
        if !course.isPassing { return .red }
        if let v = course.scoreValue {
            if v >= 85 { return .green }
            if v >= 75 { return .accentColor }
            return .orange
        }
        return .primary
    }

    private func formatNumber(_ v: Double) -> String {
        if abs(v.rounded() - v) < 0.001 {
            return String(Int(v.rounded()))
        }
        return String(format: "%.2g", v)
    }

    private var notLoggedInView: some View {
        ContentUnavailableView {
            Label("尚未登录教务账号", systemImage: "graduationcap")
        } description: {
            Text("登录后即可一键同步入学以来全部学业成绩与绩点统计")
        } actions: {
            Button("登录教务账号") { showLogin = true }
                .buttonStyle(.borderedProminent)
        }
    }

    private var emptyGradesView: some View {
        ContentUnavailableView {
            Label("暂无学业成绩", systemImage: "doc.text.magnifyingglass")
        } description: {
            Text(model.gradesError ?? "点击下方按钮从教务系统获取入学以来全部成绩")
        } actions: {
            Button("立即获取") {
                Task { await model.refreshGrades(); AppToastCenter.shared.show("学业成绩已刷新") }
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

private struct GradeCourseDetailSheet: View {
    let course: GradeCourse
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("成绩概览") {
                    LabeledContent("成绩", value: course.score)
                    LabeledContent("绩点", value: String(format: "%.2f", course.gpa))
                    LabeledContent("学分绩点", value: String(format: "%.2f", course.creditGpa))
                    LabeledContent("获得学分", value: "\(course.earnedCredit) / \(course.credit)")
                }

                Section("课程信息") {
                    if !course.code.isEmpty {
                        LabeledContent("课程代码", value: course.code)
                    }
                    LabeledContent("学年学期", value: course.termName)
                    if !course.category.isEmpty {
                        LabeledContent("课程类别", value: course.category)
                    }
                    if course.hours > 0 {
                        LabeledContent("总学时", value: String(format: "%.0f", course.hours))
                    }
                    if !course.nature.isEmpty {
                        LabeledContent("修读性质", value: course.nature)
                    }
                    if !course.examType.isEmpty {
                        LabeledContent("考核方式", value: course.examType)
                    }
                    if !course.acquireType.isEmpty {
                        LabeledContent("取得方式", value: course.acquireType)
                    }
                    if !course.note.isEmpty {
                        LabeledContent("备注", value: course.note)
                    }
                }
            }
            .navigationTitle(course.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
