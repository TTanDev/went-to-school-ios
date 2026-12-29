import SwiftUI

struct ExamsView: View {
    @EnvironmentObject private var model: AppModel

    @State private var selectedTermCode: String = ""
    @State private var selectedEntry: ExamEntry?
    @State private var detailDetent: PresentationDetent = .medium
    @State private var showLogin = false

    private var activeTerm: ExamTerm? {
        guard let schedule = model.exams else { return nil }
        if !selectedTermCode.isEmpty, let matched = schedule.term(for: selectedTermCode) {
            return matched
        }
        return schedule.latestTerm
    }

    private var sortedEntries: [ExamEntry] {
        activeTerm?.allEntriesSorted ?? []
    }

    private var upcomingEntries: [ExamEntry] {
        let now = Date()
        return sortedEntries.filter { !$0.isFinished(at: now) }
    }

    private var finishedEntries: [ExamEntry] {
        let now = Date()
        return sortedEntries.filter { $0.isFinished(at: now) }
    }

    var body: some View {
        Group {
            if !model.hasCredential && model.exams == nil {
                notLoggedInView
            } else if let schedule = model.exams {
                examsList(schedule)
            } else if model.examsBusy {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在从教务系统获取考试安排…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyExamsView
            }
        }
        .navigationTitle("考试安排")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if model.hasCredential {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await model.refreshExams(termCode: selectedTermCode.isEmpty ? nil : selectedTermCode)
                            syncSelectedTerm()
                            AppToastCenter.shared.show("考试安排已刷新")
                        }
                    } label: {
                        if model.examsBusy {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(model.examsBusy)
                }
            }
        }
        .sheet(item: $selectedEntry, onDismiss: { detailDetent = .medium }) { entry in
            ExamDetailSheet(entry: entry)
                .id(entry.id)
                .presentationDetents([.medium, .large], selection: $detailDetent)
                .presentationDragIndicator(.visible)
                .onAppear { detailDetent = .medium }
        }
        .sheet(isPresented: $showLogin) {
            JwxtLoginView()
        }
        .task {
            syncSelectedTerm()
            if model.hasCredential && model.exams == nil && !model.examsBusy {
                await model.refreshExams()
                syncSelectedTerm()
            }
        }
    }

    private func syncSelectedTerm() {
        guard let schedule = model.exams else { return }
        if selectedTermCode.isEmpty || !schedule.availableTerms.contains(where: { $0.code == selectedTermCode }) {
            selectedTermCode = schedule.latestTerm?.xnxq ?? schedule.availableTerms.first?.code ?? ""
        }
    }

    private func examsList(_ schedule: ExamSchedule) -> some View {
        List {
            if let error = model.examsError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            if !schedule.availableTerms.isEmpty {
                Section {
                    if schedule.availableTerms.count > 1 {
                        Picker("学期", selection: $selectedTermCode) {
                            ForEach(schedule.availableTerms) { term in
                                Text(term.name).tag(term.code)
                            }
                        }
                        .onChange(of: selectedTermCode) { _, newCode in
                            guard !newCode.isEmpty, schedule.term(for: newCode) == nil else { return }
                            Task { await model.refreshExams(termCode: newCode); AppToastCenter.shared.show("考试安排已刷新") }
                        }
                    } else if let only = schedule.availableTerms.first {
                        LabeledContent("当前学期", value: only.name)
                    }
                } footer: {
                    Text("仅显示教务系统已发布考试的学期 · 更新于 \(schedule.updatedAt.formatted(.dateTime.month().day().hour().minute()))")
                }
            }

            if model.examsBusy && activeTerm == nil {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 12)
                }
            } else if schedule.availableTerms.isEmpty {
                Section {
                    Text("教务系统暂未发布任何学期的考试安排")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 16)
                }
            } else if sortedEntries.isEmpty {
                Section {
                    Text("该学期暂无检索到考试安排")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 16)
                }
            } else {
                if !upcomingEntries.isEmpty {
                    Section {
                        ForEach(upcomingEntries) { entry in
                            Button {
                                selectedEntry = entry
                            } label: {
                                examRow(entry, finished: false)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Text("待考课程")
                            Spacer()
                            Text("\(upcomingEntries.count) 门")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if !finishedEntries.isEmpty {
                    Section {
                        ForEach(finishedEntries) { entry in
                            Button {
                                selectedEntry = entry
                            } label: {
                                examRow(entry, finished: true)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Text("已结束")
                            Spacer()
                            Text("\(finishedEntries.count) 门")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await model.refreshExams(termCode: selectedTermCode.isEmpty ? nil : selectedTermCode)
            syncSelectedTerm()
            AppToastCenter.shared.show("考试安排已刷新")
        }
    }

    private func examRow(_ entry: ExamEntry, finished: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(entry.courseName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(finished ? .secondary : .primary)
                        .lineLimit(2)
                }

                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "clock")
                        .font(.system(size: 12))
                        .frame(width: 14, alignment: .center)
                        .foregroundStyle(entry.timeParseFailed ? .orange : .secondary)
                    Text(entry.formattedTimeLine + (entry.week.map { " · 第\($0)周" } ?? ""))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(entry.timeParseFailed ? .orange : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                if !entry.formattedLocation.isEmpty {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 12))
                            .frame(width: 14, alignment: .center)
                            .foregroundStyle(.secondary)
                        Text(entry.formattedLocation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }

            Spacer(minLength: 8)

            countdownBadge(for: entry, finished: finished)
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func countdownBadge(for entry: ExamEntry, finished: Bool) -> some View {
        if finished {
            Text("已结束")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(.tertiarySystemFill), in: Capsule())
        } else if entry.timeParseFailed {
            Text("待核对")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.14), in: Capsule())
        } else if let days = entry.daysUntil() {
            let label = days == 0 ? "今天" : (days == 1 ? "明天" : "\(days)天后")
            let tint: Color = days <= 1 ? .red : (days <= 7 ? .orange : .accentColor)
            Text(label)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(tint.opacity(0.14), in: Capsule())
        }
    }

    private var notLoggedInView: some View {
        ContentUnavailableView {
            Label("尚未登录教务账号", systemImage: "calendar.badge.clock")
        } description: {
            Text("登录后即可自动同步最新已发布学期的考试安排")
        } actions: {
            Button("登录教务账号") { showLogin = true }
                .buttonStyle(.borderedProminent)
        }
    }

    private var emptyExamsView: some View {
        ContentUnavailableView {
            Label("暂无考试安排", systemImage: "calendar.badge.clock")
        } description: {
            Text(model.examsError ?? "点击下方按钮从教务系统获取考试安排")
        } actions: {
            Button("立即获取") {
                Task {
                    await model.refreshExams()
                    syncSelectedTerm()
                    AppToastCenter.shared.show("考试安排已刷新")
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

private struct ExamDetailSheet: View {
    let entry: ExamEntry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("考试信息") {
                    LabeledContent("考试时间", value: entry.formattedTimeLine)
                    if let week = entry.week {
                        LabeledContent("考试周次", value: "第 \(week) 周")
                    }
                    if entry.timeParseFailed {
                        LabeledContent("原始时间", value: entry.rawTime)
                    }
                    LabeledContent("考试地点", value: entry.formattedLocation.isEmpty ? "未公布" : entry.formattedLocation)
                    LabeledContent("座位号", value: entry.seat ?? "未公布")
                }

                Section("课程与轮次") {
                    if !entry.courseCode.isEmpty {
                        LabeledContent("课程代码", value: entry.courseCode)
                    }
                    if entry.credit > 0 {
                        LabeledContent("学分", value: String(format: "%.1f", entry.credit))
                    }
                    if !entry.roundName.isEmpty {
                        LabeledContent("考试轮次", value: entry.roundName)
                    }
                }
            }
            .navigationTitle(entry.courseName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
