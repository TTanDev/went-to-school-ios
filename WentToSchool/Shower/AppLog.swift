import Foundation
import Combine
import UIKit

/// 一条运行日志
struct LogLine: Identifiable, Hashable {
    enum Level: String {
        case info = "I"
        case warn = "W"
        case error = "E"
    }

    let id = UUID()
    let time: Date
    let level: Level
    let message: String
    let detail: String?

    var timeText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.SSS"
        return f.string(from: time)
    }
}

/// 应用内运行日志（仅保留对开发测试有用的关键链路日志，无开发者模式分级）。
/// 手机号、loginCode、签名、明文密码均经过 `LogRedactor.mask` 脱敏。
final class AppLog: ObservableObject {
    static let shared = AppLog()

    private let maxMemoryLines = 3000
    private let maxFileSize = 8 * 1024 * 1024   // 8MB

    @Published private(set) var lines: [LogLine] = []

    private let fileURL: URL
    private let queue = DispatchQueue(label: "wenttoschool.applog", qos: .utility)
    private let df: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        return f
    }()

    static let exportExtension = "wtslog"

    private init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = dir.appendingPathComponent("wenttoschool-runtime.log")
    }

    // MARK: - 写入

    func i(_ message: String, _ detail: String? = nil) { append(.info, message, detail) }
    func w(_ message: String, _ detail: String? = nil) { append(.warn, message, detail) }
    func e(_ message: String, _ detail: String? = nil) { append(.error, message, detail) }

    private func append(_ level: LogLine.Level, _ message: String, _ detail: String?) {
        let line = LogLine(
            time: Date(),
            level: level,
            message: Self.mask(message),
            detail: detail.map(Self.mask)
        )

        if Thread.isMainThread {
            push(line)
        } else {
            DispatchQueue.main.async { [weak self] in self?.push(line) }
        }

        queue.async { [weak self] in
            guard let self else { return }
            var text = "[\(self.df.string(from: line.time))] [\(line.level.rawValue)] \(line.message)\n"
            if let d = line.detail, !d.isEmpty {
                text += "  \(d.replacingOccurrences(of: "\n", with: "\n  "))\n"
            }
            self.appendFile(text)
        }
    }

    private func push(_ line: LogLine) {
        lines.append(line)
        if lines.count > maxMemoryLines {
            lines.removeFirst(lines.count - maxMemoryLines)
        }
    }

    private func appendFile(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? data.write(to: fileURL)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        defer { try? handle.close() }
        if let size = try? handle.seekToEnd(), size > UInt64(maxFileSize) {
            trimOldest(handle: handle, currentSize: size)
        }
        try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    private func trimOldest(handle: FileHandle, currentSize: UInt64) {
        guard let all = try? Data(contentsOf: fileURL), !all.isEmpty else { return }
        let dropBytes = Int(currentSize / 4)
        guard dropBytes > 0, dropBytes < all.count else {
            try? handle.truncate(atOffset: 0)
            return
        }
        var cut = dropBytes
        while cut < all.count, all[cut] != 0x0A { cut += 1 }
        if cut < all.count { cut += 1 }
        let kept = all.subdata(in: cut..<all.count)
        try? handle.truncate(atOffset: 0)
        try? handle.seek(toOffset: 0)
        try? handle.write(contentsOf: kept)
        let note = "[\(df.string(from: Date()))] [I] —— 以上更早的日志已按容量上限丢弃，此处为保留段起点 ——\n"
        if let noteData = note.data(using: .utf8) {
            try? handle.seekToEnd()
            try? handle.write(contentsOf: noteData)
        }
    }

    // MARK: - 导出

    func exportFile(note: String? = nil, limit: Int? = nil,
                    fileExtension: String = AppLog.exportExtension) -> URL? {
        guard let text = exportedText(note: note, limit: limit),
              let stamp = exportStamp() else { return nil }

        let name = "wenttoschool-log-\(stamp).\(fileExtension)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    func exportedText(note: String? = nil, limit: Int? = nil) -> String? {
        let history = queue.sync {
            (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        }
        var recent = history.split(separator: "\n", omittingEmptySubsequences: false)
        if recent.last == "" { recent.removeLast() }
        if recent.isEmpty {
            let memory = lines.map { line in
                var text = "[\(line.timeText)] [\(line.level.rawValue)] \(line.message)"
                if let detail = line.detail, !detail.isEmpty {
                    text += "\n  " + detail.replacingOccurrences(of: "\n", with: "\n  ")
                }
                return text
            }.joined(separator: "\n")
            recent = memory.split(separator: "\n", omittingEmptySubsequences: false)
            if recent.last == "" { recent.removeLast() }
        }
        guard !recent.isEmpty else { w("没有可导出的日志"); return nil }

        let exported: [Substring]
        if let limit, limit > 0, recent.count > limit {
            exported = Array(recent.suffix(limit))
        } else {
            exported = recent
        }
        let truncated = exported.count < recent.count

        return header(note: note,
                      totalLines: recent.count, exportedLines: exported.count,
                      truncated: truncated)
            + "\n"
            + exported.joined(separator: "\n")
            + "\n"
    }

    private func exportStamp() -> String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    private func header(note: String?,
                        totalLines: Int, exportedLines: Int, truncated: Bool) -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let dfFull = DateFormatter()
        dfFull.locale = Locale(identifier: "en_US_POSIX")
        dfFull.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var s = """
        # 上了个学 iOS 运行日志
        导出时间: \(dfFull.string(from: Date()))
        App 版本: \(version) (\(build))
        设备: \(UIDevice.modelIdentifier) / \(UIDevice.osName) \(UIDevice.osVersion)
        趣智校园登录: \(Session.shared.isLoggedIn ? "是（projectId=\(Session.shared.projectId)）" : "否")
        行数: \(exportedLines) / \(totalLines)\(truncated ? "（已截取末尾）" : "（全量）")

        """
        if let note, !note.isEmpty { s += "备注: \(note)\n\n" }
        return s
    }

    func clear() {
        lines.removeAll()
        queue.async { [weak self] in
            guard let self else { return }
            try? FileManager.default.removeItem(at: self.fileURL)
        }
    }

    func fileStats(completion: @escaping (Int, Int) -> Void) {
        queue.async { [weak self] in
            guard let self, let data = try? Data(contentsOf: self.fileURL) else {
                DispatchQueue.main.async { completion(0, 0) }
                return
            }
            let newlines = data.reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) }
            let bytes = data.count
            DispatchQueue.main.async { completion(bytes, newlines) }
        }
    }

    static func mask(_ s: String) -> String {
        LogRedactor.mask(s)
    }
}
