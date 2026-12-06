import SwiftUI
import UIKit

struct LogView: View {
    let onBack: () -> Void
    var showsHeader: Bool = true
    @ObservedObject private var log = AppLog.shared
    @Environment(\.appColors) private var colors

    @State private var filter: Filter = .all
    @State private var searchText = ""
    private struct Export: Identifiable {
        let id = UUID()
        let url: URL
    }
    @State private var export: Export?
    @State private var exportFailed = false
    @State private var showsExportOptions = false
    @State private var fileBytes = 0
    @State private var fileLines = 0

    private enum Filter: String, CaseIterable {
        case all = "全部", warn = "警告", error = "错误"
    }

    private var visible: [LogLine] {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return log.lines.filter { line in
            let matchesLevel = filter == .all
                || (filter == .warn && line.level == .warn)
                || (filter == .error && line.level == .error)
            return matchesLevel && (keyword.isEmpty
                || line.message.localizedCaseInsensitiveContains(keyword)
                || (line.detail ?? "").localizedCaseInsensitiveContains(keyword))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsHeader {
                HStack {
                    Text("运行日志 (\(log.lines.count))")
                        .font(.system(size: 16, weight: .bold)).foregroundStyle(colors.textPrimary)
                    Spacer()
                    Button(action: onBack) {
                        Image(systemName: "xmark").font(.system(size: 18))
                            .foregroundStyle(colors.textSecondary).frame(width: 44, height: 44)
                    }.accessibilityLabel("关闭")
                }
                .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 8)
                Divider().overlay(colors.border)
            }
            HStack(spacing: 8) {
                ForEach(Filter.allCases, id: \.self) { item in
                    Button { filter = item } label: {
                        Text(item.rawValue).font(.system(size: 12))
                            .foregroundStyle(filter == item ? colors.onAccent : colors.textSecondary)
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(filter == item ? colors.accent : colors.surfaceVariant)
                            .clipShape(Capsule())
                    }.accessibilityAddTraits(filter == item ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 14).padding(.top, 10)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(colors.textSecondary)
                TextField("搜索日志内容", text: $searchText)
                    .font(.system(size: 13)).foregroundStyle(colors.textPrimary)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(colors.textSecondary)
                    }.accessibilityLabel("清除搜索")
                }
            }
            .padding(10).background(colors.surfaceVariant).clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 14).padding(.vertical, 8)
            if visible.isEmpty {
                Text(log.lines.isEmpty ? "暂无日志" : "暂无匹配日志")
                    .font(.system(size: 14)).foregroundStyle(colors.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(visible) { line in
                            Text(formatted(line)).font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(colors.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        }
                    }.padding(.horizontal, 14).padding(.vertical, 8)
                }.scrollDismissesKeyboard(.interactively)
            }
            Divider().overlay(colors.border)
            if fileBytes > 0 {
                Text("文件已记录 \(fileLines) 行 · \(byteText(fileBytes))（上限 8MB）")
                    .font(.system(size: 11))
                    .foregroundStyle(colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 8)
            }
            HStack(spacing: 12) {
                Button {
                    log.clear()
                    fileBytes = 0
                    fileLines = 0
                } label: {
                    Text("清空").font(.system(size: 14)).foregroundStyle(colors.accent)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(colors.border))
                }
                Button { showsExportOptions = true } label: {
                    Text("导出/分享").font(.system(size: 14)).frame(maxWidth: .infinity)
                }.buttonStyle(AccentButtonStyle(colors: colors, radius: 12, height: 44))
            }.padding(16)
            if exportFailed {
                Text("导出日志失败，请重试").font(.system(size: 12))
                    .foregroundStyle(colors.warning).padding(.bottom, 12)
            }
        }
        .background(colors.solidSurface.ignoresSafeArea())
        .onAppear { refreshFileStats() }
        .confirmationDialog("导出日志", isPresented: $showsExportOptions, titleVisibility: .visible) {
            Button("发送文件（.\(AppLog.exportExtension)）") { exportLog() }
            Button("发送文件（.txt，便于直接预览）") { exportLog(fileExtension: "txt") }
            Button("复制内容到剪贴板") { copyToPasteboard() }
            Button("取消", role: .cancel) {}
        }
        .sheet(item: $export) { item in
            ShareSheet(items: [item.url])
        }
    }

    private func copyToPasteboard() {
        guard let text = log.exportedText() else {
            exportFailed = true
            return
        }
        UIPasteboard.general.string = text
        exportFailed = false
    }

    private func refreshFileStats() {
        log.fileStats { bytes, lines in
            fileBytes = bytes
            fileLines = lines
        }
    }

    private func byteText(_ bytes: Int) -> String {
        if bytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
        }
        return "\(bytes / 1024) KB"
    }

    private func formatted(_ line: LogLine) -> String {
        var text = "[\(line.timeText)] [\(line.level.rawValue)] \(line.message)"
        if let detail = line.detail, !detail.isEmpty { text += "\n  " + detail }
        return text
    }

    private func exportLog(fileExtension: String = AppLog.exportExtension) {
        guard let url = log.exportFile(fileExtension: fileExtension) else {
            exportFailed = true
            return
        }
        exportFailed = false
        export = Export(url: url)
    }
}
