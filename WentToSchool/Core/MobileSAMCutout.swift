import SwiftUI
import UIKit
import CoreML
import Compression
import ImageIO
import UniformTypeIdentifiers

// MARK: - 1. 纯 Swift ZIP 解压器（基于系统 Compression 框架，零第三方依赖）

enum SimpleZipError: LocalizedError {
    case invalidArchive
    case unsupportedCompression(UInt16)
    case decompressionFailed

    var errorDescription: String? {
        switch self {
        case .invalidArchive: return "模型压缩包格式无效或已损坏"
        case .unsupportedCompression(let m): return "不支持的压缩方式 (\(m))"
        case .decompressionFailed: return "模型文件解压失败"
        }
    }
}

enum SimpleZipExtractor {
    static func extract(zipURL: URL, to destDir: URL) throws {
        let data = try Data(contentsOf: zipURL, options: .mappedIfSafe)
        let bytes = [UInt8](data)
        let count = bytes.count
        guard count >= 22 else { throw SimpleZipError.invalidArchive }

        func readU16(_ offset: Int) -> UInt16 {
            UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
        }
        func readU32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }

        // 查找 End of Central Directory (0x06054b50)
        let minSearch = max(0, count - 65557)
        var eocdOffset = -1
        var pos = count - 22
        while pos >= minSearch {
            if bytes[pos] == 0x50, bytes[pos + 1] == 0x4b, bytes[pos + 2] == 0x05, bytes[pos + 3] == 0x06 {
                eocdOffset = pos
                break
            }
            pos -= 1
        }
        guard eocdOffset >= 0 else { throw SimpleZipError.invalidArchive }

        let totalEntries = Int(readU16(eocdOffset + 10))
        let cdOffset = Int(readU32(eocdOffset + 16))
        guard cdOffset >= 0, cdOffset < count else { throw SimpleZipError.invalidArchive }

        let fm = FileManager.default
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        var cursor = cdOffset
        for _ in 0..<totalEntries {
            guard cursor + 46 <= count,
                  readU32(cursor) == 0x02014b50 else {
                throw SimpleZipError.invalidArchive
            }
            let method = readU16(cursor + 10)
            let compSize = Int(readU32(cursor + 20))
            let uncompSize = Int(readU32(cursor + 24))
            let nameLen = Int(readU16(cursor + 28))
            let extraLen = Int(readU16(cursor + 30))
            let commentLen = Int(readU16(cursor + 32))
            let localHeaderOffset = Int(readU32(cursor + 42))

            let nameStart = cursor + 46
            guard nameStart + nameLen <= count else { throw SimpleZipError.invalidArchive }
            let nameData = Data(bytes[nameStart..<(nameStart + nameLen)])
            let entryName = String(data: nameData, encoding: .utf8) ?? ""
            cursor = nameStart + nameLen + extraLen + commentLen

            // 安全过滤路径穿越与 macOS 资源叉
            if entryName.isEmpty || entryName.contains("..") || entryName.hasPrefix("/") || entryName.hasPrefix("__MACOSX/") {
                continue
            }
            let targetURL = destDir.appendingPathComponent(entryName)
            if entryName.hasSuffix("/") {
                try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
                continue
            }

            // 读取 Local File Header 定位压缩数据起点
            guard localHeaderOffset + 30 <= count,
                  readU32(localHeaderOffset) == 0x04034b50 else {
                throw SimpleZipError.invalidArchive
            }
            let localNameLen = Int(readU16(localHeaderOffset + 26))
            let localExtraLen = Int(readU16(localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compSize
            guard dataStart >= 0, dataEnd <= count else { throw SimpleZipError.invalidArchive }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            if method == 0 {
                let raw = Data(bytes[dataStart..<dataEnd])
                try raw.write(to: targetURL, options: .atomic)
            } else if method == 8 {
                if uncompSize == 0 {
                    try Data().write(to: targetURL, options: .atomic)
                } else {
                    var outBuffer = Data(count: uncompSize)
                    let decodedCount = outBuffer.withUnsafeMutableBytes { dstPtr in
                        bytes.withUnsafeBytes { srcPtr in
                            let srcBase = srcPtr.baseAddress!.advanced(by: dataStart).assumingMemoryBound(to: UInt8.self)
                            let dstBase = dstPtr.baseAddress!.assumingMemoryBound(to: UInt8.self)
                            return compression_decode_buffer(
                                dstBase, uncompSize,
                                srcBase, compSize,
                                nil,
                                COMPRESSION_ZLIB
                            )
                        }
                    }
                    guard decodedCount == uncompSize else {
                        throw SimpleZipError.decompressionFailed
                    }
                    try outBuffer.write(to: targetURL, options: .atomic)
                }
            } else {
                throw SimpleZipError.unsupportedCompression(method)
            }
        }
    }
}

// MARK: - 2. MobileSAM 模型下载与本地存储管理（OSS 按需拉取）

@MainActor
final class MobileSAMModelManager: NSObject, ObservableObject {
    static let shared = MobileSAMModelManager()
    static let downloadURLs: [URL] = [
        URL(string: "https://ttan-wtsa.oss-cn-guangzhou.aliyuncs.com/models/mobilesam-ios.zip")!,
        URL(string: "https://github.com/TTanDev/went-to-school-ios/releases/download/models-mobilesam/mobilesam-ios.zip")!
    ]

    @Published private(set) var isDownloaded: Bool = false
    @Published private(set) var isDownloading: Bool = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var statusText: String = ""

    let modelDir: URL
    var encoderURL: URL { modelDir.appendingPathComponent("mobile_sam_encoder.mlmodelc") }
    var decoderURL: URL { modelDir.appendingPathComponent("mobile_sam_decoder.mlmodelc") }
    var weightsURL: URL { modelDir.appendingPathComponent("mobile_sam_prompt_encoder_weights.json") }

    private var downloadTask: URLSessionDownloadTask?
    private var downloadContinuation: CheckedContinuation<URL, Error>?
    private lazy var urlSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 300
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    private override init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.modelDir = base.appendingPathComponent("MobileSAM", isDirectory: true)
        super.init()
        refreshStatus()
    }

    func refreshStatus() {
        let fm = FileManager.default
        isDownloaded = fm.fileExists(atPath: encoderURL.path)
            && fm.fileExists(atPath: decoderURL.path)
            && fm.fileExists(atPath: weightsURL.path)
    }

    func downloadAndInstall() async throws {
        guard !isDownloading else { return }
        isDownloading = true
        progress = 0
        statusText = "正在连接 OSS 下载抠图模型…"
        defer {
            isDownloading = false
            downloadTask = nil
        }

        var lastError: Error?
        var downloadedZipURL: URL?
        for (idx, url) in Self.downloadURLs.enumerated() {
            if idx > 0 {
                progress = 0
                statusText = "正在切换备用线路下载模型…"
            }
            do {
                downloadedZipURL = try await withCheckedThrowingContinuation { cont in
                    self.downloadContinuation = cont
                    let task = urlSession.downloadTask(with: url)
                    self.downloadTask = task
                    task.resume()
                }
                break
            } catch {
                lastError = error
            }
        }
        guard let tempZipURL = downloadedZipURL else {
            throw lastError ?? SimpleZipError.invalidArchive
        }

        statusText = "正在解压并校验模型…"
        progress = 0.95

        let targetDir = self.modelDir
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let stagingDir = targetDir.deletingLastPathComponent().appendingPathComponent("MobileSAM_staging_\(UUID().uuidString)", isDirectory: true)
            defer {
                try? fm.removeItem(at: tempZipURL)
                try? fm.removeItem(at: stagingDir)
            }
            try SimpleZipExtractor.extract(zipURL: tempZipURL, to: stagingDir)
            if fm.fileExists(atPath: targetDir.path) {
                try fm.removeItem(at: targetDir)
            }
            try fm.moveItem(at: stagingDir, to: targetDir)
        }.value

        refreshStatus()
        guard isDownloaded else {
            throw SimpleZipError.invalidArchive
        }
        progress = 1.0
        statusText = "模型准备就绪"
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        isDownloading = false
        progress = 0
        statusText = ""
    }

    func deleteModel() {
        try? FileManager.default.removeItem(at: modelDir)
        refreshStatus()
    }
}

extension MobileSAMModelManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let ratio = totalBytesExpectedToWrite > 0
            ? min(0.92, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) * 0.92)
            : 0
        let mbDone = Double(totalBytesWritten) / (1024 * 1024)
        let mbTotal = totalBytesExpectedToWrite > 0 ? Double(totalBytesExpectedToWrite) / (1024 * 1024) : 19.0
        Task { @MainActor in
            self.progress = ratio
            self.statusText = String(format: "正在下载模型 %.1f / %.1f MB", mbDone, mbTotal)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let fm = FileManager.default
        let copyURL = fm.temporaryDirectory.appendingPathComponent("mobilesam_\(UUID().uuidString).zip")
        do {
            try fm.copyItem(at: location, to: copyURL)
            if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                try? fm.removeItem(at: copyURL)
                throw NSError(domain: "MobileSAMDownload", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "模型下载失败（HTTP \(http.statusCode)）"
                ])
            }
            Task { @MainActor in
                self.downloadContinuation?.resume(returning: copyURL)
                self.downloadContinuation = nil
            }
        } catch {
            Task { @MainActor in
                self.downloadContinuation?.resume(throwing: error)
                self.downloadContinuation = nil
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        Task { @MainActor in
            self.downloadContinuation?.resume(throwing: error)
            self.downloadContinuation = nil
        }
    }
}

// MARK: - 3. 图片/动图解码、裁切、透明通道检测与编码

struct AvatarMediaFrames {
    let frames: [UIImage]
    let delays: [Double]
    let isAlphaCapableFormat: Bool
    let isAnimated: Bool
    let formatName: String
}

enum AvatarImageCodec {
    static let maxAnimatedFrames = 36

    static func decode(from data: Data) -> AvatarMediaFrames? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }

        let typeID = (CGImageSourceGetType(source) as String?)?.lowercased() ?? ""
        let isPNG = typeID.contains("png")
        let isGIF = typeID.contains("gif")
        let isWebP = typeID.contains("webp")
        let isAlphaCapable = isPNG || isGIF || isWebP
        let formatName: String = isGIF ? "GIF" : (isPNG ? "PNG" : (isWebP ? "WebP" : "常规图片"))

        if count == 1 {
            guard let raw = UIImage(data: data) else { return nil }
            let normalized = normalizeOrientation(raw)
            return AvatarMediaFrames(
                frames: [normalized],
                delays: [0.1],
                isAlphaCapableFormat: isAlphaCapable,
                isAnimated: false,
                formatName: formatName
            )
        }

        // 多帧动图抽帧上限（保持总时长一致，兼顾逐帧抠图速度与内存）
        let strideStep = max(1, Int(ceil(Double(count) / Double(maxAnimatedFrames))))
        var frames: [UIImage] = []
        var delays: [Double] = []
        var i = 0
        while i < count {
            if let cg = CGImageSourceCreateImageAtIndex(source, i, nil) {
                frames.append(UIImage(cgImage: cg))
                var combinedDelay = 0.0
                for k in i..<min(i + strideStep, count) {
                    combinedDelay += frameDelay(source: source, index: k)
                }
                delays.append(max(combinedDelay, 0.03))
            }
            i += strideStep
        }
        guard !frames.isEmpty else { return nil }
        return AvatarMediaFrames(
            frames: frames,
            delays: delays,
            isAlphaCapableFormat: isAlphaCapable,
            isAnimated: frames.count > 1,
            formatName: formatName
        )
    }

    static func normalizeOrientation(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    /// 按归一化裁切框裁切并保持用户自由裁选的真实宽高比（最长边缩放至 maxSide）
    static func crop(image: UIImage, normalizedRect: CGRect, maxSide: Int) -> UIImage {
        let imgW = max(image.size.width * image.scale, 1)
        let imgH = max(image.size.height * image.scale, 1)
        let cropW = max(normalizedRect.width * imgW, 1)
        let cropH = max(normalizedRect.height * imgH, 1)
        let scale = CGFloat(maxSide) / max(cropW, cropH)
        let outW = max(1, (cropW * scale).rounded())
        let outH = max(1, (cropH * scale).rounded())
        let out = CGSize(width: outW, height: outH)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let nw = max(normalizedRect.width, 0.001)
        let nh = max(normalizedRect.height, 0.001)
        let drawRect = CGRect(
            x: -normalizedRect.origin.x / nw * out.width,
            y: -normalizedRect.origin.y / nh * out.height,
            width: out.width / nw,
            height: out.height / nh
        )
        return UIGraphicsImageRenderer(size: out, format: format).image { _ in
            image.draw(in: drawRect)
        }
    }

    /// 扫描图像 Alpha 通道，判断是否存在真正的透明像素
    static func hasTransparentPixels(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return false }
        let alphaInfo = cg.alphaInfo
        if alphaInfo == .none || alphaInfo == .noneSkipFirst || alphaInfo == .noneSkipLast {
            return false
        }
        let sampleSize = 64
        var rgba = [UInt8](repeating: 255, count: sampleSize * sampleSize * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }
        ctx.clear(CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        var transparentCount = 0
        for i in stride(from: 3, to: rgba.count, by: 4) {
            if rgba[i] < 245 {
                transparentCount += 1
                if transparentCount >= 4 { return true }
            }
        }
        return false
    }

    static func encodeAnimatedGIF(frames: [UIImage], delays: [Double]) -> Data? {
        guard !frames.isEmpty else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            return nil
        }
        let fileProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0,
                kCGImagePropertyGIFHasGlobalColorMap: false
            ]
        ]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)

        for (idx, frame) in frames.enumerated() {
            guard let cg = frame.cgImage else { continue }
            let delay = idx < delays.count ? max(delays[idx], 0.03) : 0.1
            let frameProps: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFUnclampedDelayTime: delay,
                    kCGImagePropertyGIFDelayTime: delay
                ]
            ]
            CGImageDestinationAddImage(dest, cg, frameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func frameDelay(source: CGImageSource, index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }
        if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let d = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, d > 0.01 { return max(d, 0.02) }
            if let d = gif[kCGImagePropertyGIFDelayTime] as? Double, d > 0.01 { return max(d, 0.02) }
        }
        if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            if let d = webp[kCGImagePropertyWebPUnclampedDelayTime] as? Double, d > 0.01 { return max(d, 0.02) }
            if let d = webp[kCGImagePropertyWebPDelayTime] as? Double, d > 0.01 { return max(d, 0.02) }
        }
        return 0.1
    }
}

// MARK: - 4. MobileSAM CoreML 推理引擎（编码器 + Swift 提示编码器 + 解码器）

struct SAMPromptPoint: Identifiable, Equatable {
    let id = UUID()
    /// 归一化坐标 (0...1, 0...1)
    let x: Double
    let y: Double
    /// true = 前景保留 (+), false = 背景去除 (-)
    let isForeground: Bool
}

struct SAMEncodedImage {
    let embeddings: MLMultiArray
    let resizedW: Int
    let resizedH: Int
}

final class MobileSAMEngine {
    private struct PromptWeights: Decodable {
        let embed_dim: Int
        let gaussian_matrix: [[Float]]
        let point_embeddings: [[Float]]
        let not_a_point_embed: [Float]
        let no_mask_embed: [Float]
    }

    private let encoder: MLModel
    private let decoder: MLModel
    private let weights: PromptWeights
    private let denseEmbeddings: MLMultiArray

    private let mean: [Float] = [123.675, 116.28, 103.53]
    private let std: [Float] = [58.395, 57.12, 57.375]

    init(encoderURL: URL, decoderURL: URL, weightsURL: URL) throws {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .all
        self.encoder = try MLModel(contentsOf: encoderURL, configuration: cfg)
        self.decoder = try MLModel(contentsOf: decoderURL, configuration: cfg)

        let rawJSON = try Data(contentsOf: weightsURL)
        self.weights = try JSONDecoder().decode(PromptWeights.self, from: rawJSON)

        // 预构建固定 dense_embeddings [1, 256, 64, 64]
        let dense = try MLMultiArray(shape: [1, 256, 64, 64], dataType: .float32)
        let ptr = dense.dataPointer.bindMemory(to: Float32.self, capacity: dense.count)
        let hw = 64 * 64
        for c in 0..<256 {
            let val = weights.no_mask_embed[c]
            let base = c * hw
            for i in 0..<hw {
                ptr[base + i] = val
            }
        }
        self.denseEmbeddings = dense
    }

    func encode(image: UIImage) throws -> SAMEncodedImage {
        guard let cg = image.cgImage else {
            throw NSError(domain: "MobileSAM", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法读取图像像素"])
        }
        let origW = max(cg.width, 1)
        let origH = max(cg.height, 1)
        let scale = 1024.0 / Double(max(origW, origH))
        let resizedW = min(1024, max(1, Int((Double(origW) * scale).rounded())))
        let resizedH = min(1024, max(1, Int((Double(origH) * scale).rounded())))

        var rgba = [UInt8](repeating: 0, count: resizedW * resizedH * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: resizedW,
            height: resizedH,
            bitsPerComponent: 8,
            bytesPerRow: resizedW * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw NSError(domain: "MobileSAM", code: -2, userInfo: [NSLocalizedDescriptionKey: "图像预处理失败"])
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: resizedW, height: resizedH))

        let input = try MLMultiArray(shape: [1, 3, 1024, 1024], dataType: .float32)
        let outPtr = input.dataPointer.bindMemory(to: Float32.self, capacity: input.count)
        // 先全部清零（右/下补零区域保持 0）
        outPtr.initialize(repeating: 0, count: input.count)

        let planeSize = 1024 * 1024
        let m0 = mean[0], m1 = mean[1], m2 = mean[2]
        let s0 = 1.0 / std[0], s1 = 1.0 / std[1], s2 = 1.0 / std[2]

        for y in 0..<resizedH {
            let rowDst = y * 1024
            let rowSrc = y * resizedW * 4
            for x in 0..<resizedW {
                let p = rowSrc + x * 4
                let dst = rowDst + x
                outPtr[dst] = (Float(rgba[p]) - m0) * s0
                outPtr[planeSize + dst] = (Float(rgba[p + 1]) - m1) * s1
                outPtr[2 * planeSize + dst] = (Float(rgba[p + 2]) - m2) * s2
            }
        }

        let provider = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(multiArray: input)])
        let output = try encoder.prediction(from: provider)
        guard let emb = output.featureValue(for: "image_embeddings")?.multiArrayValue else {
            throw NSError(domain: "MobileSAM", code: -3, userInfo: [NSLocalizedDescriptionKey: "图像编码失败"])
        }
        return SAMEncodedImage(embeddings: emb, resizedW: resizedW, resizedH: resizedH)
    }

    func decodeMask(encoded: SAMEncodedImage, points: [SAMPromptPoint]) throws -> [Float] {
        // CoreML 枚举支持 1..10 token（最多 9 个用户点 + 1 个补位点）
        let clamped = points.count > 9 ? Array(points.suffix(9)) : points
        var coords: [(Float, Float)] = []
        var labels: [Int] = []

        if clamped.isEmpty {
            coords.append((Float(encoded.resizedW) * 0.5, Float(encoded.resizedH) * 0.5))
            labels.append(1)
        } else {
            for pt in clamped {
                coords.append((Float(pt.x) * Float(encoded.resizedW), Float(pt.y) * Float(encoded.resizedH)))
                labels.append(pt.isForeground ? 1 : 0)
            }
        }
        // SAM 规范末尾追加 1 个 padding 点 (label = -1)
        coords.append((0, 0))
        labels.append(-1)

        let numTokens = coords.count
        let dim = weights.embed_dim
        let sparse = try MLMultiArray(shape: [1, numTokens as NSNumber, dim as NSNumber], dataType: .float32)
        let sPtr = sparse.dataPointer.bindMemory(to: Float32.self, capacity: sparse.count)

        let gm0 = weights.gaussian_matrix[0]
        let gm1 = weights.gaussian_matrix[1]
        let half = dim / 2

        for i in 0..<numTokens {
            let base = i * dim
            let label = labels[i]
            if label < 0 {
                for d in 0..<dim {
                    sPtr[base + d] = weights.not_a_point_embed[d]
                }
            } else {
                let nx = (coords[i].0 + 0.5) / 1024.0 * 2.0 - 1.0
                let ny = (coords[i].1 + 0.5) / 1024.0 * 2.0 - 1.0
                let labelEmb = weights.point_embeddings[label]
                for j in 0..<half {
                    let angle = (nx * gm0[j] + ny * gm1[j]) * 2.0 * Float.pi
                    sPtr[base + j] = sinf(angle) + labelEmb[j]
                    sPtr[base + half + j] = cosf(angle) + labelEmb[half + j]
                }
            }
        }

        let provider = try MLDictionaryFeatureProvider(dictionary: [
            "image_embeddings": MLFeatureValue(multiArray: encoded.embeddings),
            "sparse_embeddings": MLFeatureValue(multiArray: sparse),
            "dense_embeddings": MLFeatureValue(multiArray: denseEmbeddings)
        ])
        let out = try decoder.prediction(from: provider)
        guard let masksArr = out.featureValue(for: "masks")?.multiArrayValue,
              let iouArr = out.featureValue(for: "iou_predictions")?.multiArrayValue else {
            throw NSError(domain: "MobileSAM", code: -4, userInfo: [NSLocalizedDescriptionKey: "遮罩解码失败"])
        }

        // 选择 IoU 最高的通道（0..2）
        let numMasks = masksArr.shape[1].intValue
        var bestIdx = 0
        var bestIoU: Float = -Float.greatestFiniteMagnitude
        let iouStride = iouArr.strides.last?.intValue ?? 1
        let iouPtr = iouArr.dataPointer.bindMemory(to: Float32.self, capacity: iouArr.count)
        for m in 0..<numMasks {
            let v = iouPtr[m * iouStride]
            if v > bestIoU {
                bestIoU = v
                bestIdx = m
            }
        }

        // 提取 [1, bestIdx, 256, 256]
        let s1 = masksArr.strides[1].intValue
        let s2 = masksArr.strides[2].intValue
        let s3 = masksArr.strides[3].intValue
        let mPtr = masksArr.dataPointer.bindMemory(to: Float32.self, capacity: masksArr.count)
        var logits = [Float](repeating: 0, count: 256 * 256)
        let chBase = bestIdx * s1
        for y in 0..<256 {
            let rowBase = chBase + y * s2
            let dstRow = y * 256
            for x in 0..<256 {
                logits[dstRow + x] = mPtr[rowBase + x * s3]
            }
        }
        return logits
    }

    static func composite(image: UIImage, logits256: [Float], resizedW: Int, resizedH: Int) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let w = cg.width
        let h = cg.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let validMaskW = Float(resizedW) / 1024.0 * 256.0
        let validMaskH = Float(resizedH) / 1024.0 * 256.0

        for y in 0..<h {
            let my = (Float(y) + 0.5) / Float(h) * validMaskH - 0.5
            let y0 = max(0, min(255, Int(floorf(my))))
            let y1 = min(255, y0 + 1)
            let fy = max(0, min(1, my - Float(y0)))

            for x in 0..<w {
                let mx = (Float(x) + 0.5) / Float(w) * validMaskW - 0.5
                let x0 = max(0, min(255, Int(floorf(mx))))
                let x1 = min(255, x0 + 1)
                let fx = max(0, min(1, mx - Float(x0)))

                let v00 = logits256[y0 * 256 + x0]
                let v10 = logits256[y0 * 256 + x1]
                let v01 = logits256[y1 * 256 + x0]
                let v11 = logits256[y1 * 256 + x1]
                let top = v00 + (v10 - v00) * fx
                let bot = v01 + (v11 - v01) * fx
                let logit = top + (bot - top) * fy

                // 柔和抗锯齿边缘过渡（logit > 0 为前景）
                let alphaF = max(0, min(1, (logit + 0.35) / 0.70))
                let p = (y * w + x) * 4
                let origA = Float(rgba[p + 3]) / 255.0
                let newA = origA * alphaF
                if origA > 0.001 {
                    let scale = newA / origA
                    rgba[p] = UInt8(max(0, min(255, Int((Float(rgba[p]) * scale).rounded()))))
                    rgba[p + 1] = UInt8(max(0, min(255, Int((Float(rgba[p + 1]) * scale).rounded()))))
                    rgba[p + 2] = UInt8(max(0, min(255, Int((Float(rgba[p + 2]) * scale).rounded()))))
                    rgba[p + 3] = UInt8(max(0, min(255, Int((newA * 255.0).rounded()))))
                } else {
                    rgba[p] = 0; rgba[p + 1] = 0; rgba[p + 2] = 0; rgba[p + 3] = 0
                }
            }
        }

        guard let outCG = ctx.makeImage() else { return image }
        return UIImage(cgImage: outCG)
    }
}

// MARK: - 5. 自由比例拖拽裁选画布（四角/四边自由拉伸 + 整框拖动，兼容静态图与动图）

private struct FreeformCropCanvas: View {
    let image: UIImage
    @Binding var normRect: CGRect // x, y, width, height in 0...1

    private enum DragHandle {
        case topLeft, topRight, bottomLeft, bottomRight
        case top, bottom, left, right
        case move
    }

    @State private var activeHandle: DragHandle?
    @State private var startRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)

    var body: some View {
        GeometryReader { geo in
            let availW = max(120, geo.size.width - 36)
            let availH = max(120, geo.size.height - 24)
            let imgW = max(image.size.width, 1)
            let imgH = max(image.size.height, 1)
            let fitScale = min(availW / imgW, availH / imgH)
            let dispW = imgW * fitScale
            let dispH = imgH * fitScale
            let originX = (geo.size.width - dispW) / 2
            let originY = (geo.size.height - dispH) / 2

            let cropX = originX + normRect.minX * dispW
            let cropY = originY + normRect.minY * dispH
            let cropW = normRect.width * dispW
            let cropH = normRect.height * dispH

            ZStack(alignment: .topLeading) {
                // 原图完整展示
                Image(uiImage: image)
                    .resizable()
                    .frame(width: dispW, height: dispH)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)

                // 裁切框外部暗遮罩
                Rectangle()
                    .fill(Color.black.opacity(0.62))
                    .overlay(alignment: .topLeading) {
                        Rectangle()
                            .frame(width: cropW, height: cropH)
                            .offset(x: cropX, y: cropY)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .allowsHitTesting(false)

                // 裁切框边框 + 三分线网格 + 四角 L 型手柄
                ZStack {
                    Rectangle()
                        .strokeBorder(Color.white.opacity(0.95), lineWidth: 1.4)

                    // 三分线
                    Path { p in
                        p.move(to: CGPoint(x: cropW / 3, y: 0))
                        p.addLine(to: CGPoint(x: cropW / 3, y: cropH))
                        p.move(to: CGPoint(x: cropW * 2 / 3, y: 0))
                        p.addLine(to: CGPoint(x: cropW * 2 / 3, y: cropH))
                        p.move(to: CGPoint(x: 0, y: cropH / 3))
                        p.addLine(to: CGPoint(x: cropW, y: cropH / 3))
                        p.move(to: CGPoint(x: 0, y: cropH * 2 / 3))
                        p.addLine(to: CGPoint(x: cropW, y: cropH * 2 / 3))
                    }
                    .stroke(Color.white.opacity(0.32), lineWidth: 0.7)

                    // 四角加粗 L 型拖拽手柄
                    Path { p in
                        let arm: CGFloat = min(22, min(cropW, cropH) * 0.35)
                        // 左上
                        p.move(to: CGPoint(x: 0, y: arm)); p.addLine(to: .zero); p.addLine(to: CGPoint(x: arm, y: 0))
                        // 右上
                        p.move(to: CGPoint(x: cropW - arm, y: 0)); p.addLine(to: CGPoint(x: cropW, y: 0)); p.addLine(to: CGPoint(x: cropW, y: arm))
                        // 左下
                        p.move(to: CGPoint(x: 0, y: cropH - arm)); p.addLine(to: CGPoint(x: 0, y: cropH)); p.addLine(to: CGPoint(x: arm, y: cropH))
                        // 右下
                        p.move(to: CGPoint(x: cropW - arm, y: cropH)); p.addLine(to: CGPoint(x: cropW, y: cropH)); p.addLine(to: CGPoint(x: cropW, y: cropH - arm))
                    }
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 3.4, lineCap: .square))
                }
                .frame(width: cropW, height: cropH)
                .offset(x: cropX, y: cropY)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if activeHandle == nil {
                            startRect = normRect
                            activeHandle = hitTestHandle(
                                point: value.startLocation,
                                cropRect: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)
                            )
                        }
                        guard let handle = activeHandle else { return }
                        let dx = value.translation.width / max(dispW, 1)
                        let dy = value.translation.height / max(dispH, 1)
                        normRect = updatedRect(from: startRect, handle: handle, dx: dx, dy: dy)
                    }
                    .onEnded { _ in
                        activeHandle = nil
                    }
            )
        }
    }

    private func hitTestHandle(point: CGPoint, cropRect: CGRect) -> DragHandle? {
        let cornerR: CGFloat = 32
        let edgeR: CGFloat = 24
        let tl = CGPoint(x: cropRect.minX, y: cropRect.minY)
        let tr = CGPoint(x: cropRect.maxX, y: cropRect.minY)
        let bl = CGPoint(x: cropRect.minX, y: cropRect.maxY)
        let br = CGPoint(x: cropRect.maxX, y: cropRect.maxY)

        if hypot(point.x - tl.x, point.y - tl.y) <= cornerR { return .topLeft }
        if hypot(point.x - tr.x, point.y - tr.y) <= cornerR { return .topRight }
        if hypot(point.x - bl.x, point.y - bl.y) <= cornerR { return .bottomLeft }
        if hypot(point.x - br.x, point.y - br.y) <= cornerR { return .bottomRight }

        if abs(point.y - cropRect.minY) <= edgeR && point.x >= cropRect.minX - edgeR && point.x <= cropRect.maxX + edgeR { return .top }
        if abs(point.y - cropRect.maxY) <= edgeR && point.x >= cropRect.minX - edgeR && point.x <= cropRect.maxX + edgeR { return .bottom }
        if abs(point.x - cropRect.minX) <= edgeR && point.y >= cropRect.minY - edgeR && point.y <= cropRect.maxY + edgeR { return .left }
        if abs(point.x - cropRect.maxX) <= edgeR && point.y >= cropRect.minY - edgeR && point.y <= cropRect.maxY + edgeR { return .right }

        if cropRect.contains(point) { return .move }
        return nil
    }

    private func updatedRect(from base: CGRect, handle: DragHandle, dx: CGFloat, dy: CGFloat) -> CGRect {
        let minSize: CGFloat = 0.12
        var minX = base.minX
        var minY = base.minY
        var maxX = base.maxX
        var maxY = base.maxY

        switch handle {
        case .topLeft:
            minX = max(0, min(maxX - minSize, base.minX + dx))
            minY = max(0, min(maxY - minSize, base.minY + dy))
        case .topRight:
            maxX = min(1, max(minX + minSize, base.maxX + dx))
            minY = max(0, min(maxY - minSize, base.minY + dy))
        case .bottomLeft:
            minX = max(0, min(maxX - minSize, base.minX + dx))
            maxY = min(1, max(minY + minSize, base.maxY + dy))
        case .bottomRight:
            maxX = min(1, max(minX + minSize, base.maxX + dx))
            maxY = min(1, max(minY + minSize, base.maxY + dy))
        case .top:
            minY = max(0, min(maxY - minSize, base.minY + dy))
        case .bottom:
            maxY = min(1, max(minY + minSize, base.maxY + dy))
        case .left:
            minX = max(0, min(maxX - minSize, base.minX + dx))
        case .right:
            maxX = min(1, max(minX + minSize, base.maxX + dx))
        case .move:
            let w = base.width
            let h = base.height
            minX = max(0, min(1 - w, base.minX + dx))
            minY = max(0, min(1 - h, base.minY + dy))
            maxX = minX + w
            maxY = minY + h
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

// MARK: - 6. 棋盘格透明预览底纹

private struct CheckerboardBackground: View {
    var tileSize: CGFloat = 12
    var body: some View {
        Canvas { ctx, size in
            let cols = Int(ceil(size.width / tileSize))
            let rows = Int(ceil(size.height / tileSize))
            let light = Color(white: 0.90)
            let dark = Color(white: 0.78)
            for r in 0..<rows {
                for c in 0..<cols {
                    let rect = CGRect(x: CGFloat(c) * tileSize, y: CGFloat(r) * tileSize, width: tileSize, height: tileSize)
                    ctx.fill(Path(rect), with: .color((r + c).isMultiple(of: 2) ? light : dark))
                }
            }
        }
    }
}

// MARK: - 7. 完整全屏流水线：裁选 → 透明/格式检测 → OSS 下载模型 → MobileSAM 交互抠图

struct AvatarImportFlowSheet: View {
    let rawData: Data
    let onCancel: () -> Void
    let onComplete: (Data) -> Void

    private enum Step {
        case crop(AvatarMediaFrames)
        case downloadModel(croppedFrames: [UIImage], delays: [Double], isAnimated: Bool, reason: String)
        case cutout(croppedFrames: [UIImage], delays: [Double], isAnimated: Bool)
        case error(String)
    }

    @State private var step: Step = .error("正在读取图片…")
    @State private var freeCropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    @State private var isProcessingCrop = false

    @ObservedObject private var modelManager = MobileSAMModelManager.shared
    @State private var downloadError: String?

    // 抠图状态
    @State private var engine: MobileSAMEngine?
    @State private var firstEncoded: SAMEncodedImage?
    @State private var points: [SAMPromptPoint] = []
    @State private var isFineTuneMode = false
    @State private var isForegroundMode = true
    @State private var previewCutout: UIImage?
    @State private var isBusyCutout = false
    @State private var cutoutStatus = ""
    @State private var cutoutError: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch step {
            case .crop(let media):
                cropStage(media: media)
            case .downloadModel(let frames, let delays, let isAnimated, let reason):
                downloadModelStage(frames: frames, delays: delays, isAnimated: isAnimated, reason: reason)
            case .cutout(let frames, let delays, let isAnimated):
                cutoutStage(frames: frames, delays: delays, isAnimated: isAnimated)
            case .error(let msg):
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.yellow)
                    Text(msg)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Button("返回") { onCancel() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(24)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if let media = AvatarImageCodec.decode(from: rawData) {
                step = .crop(media)
            } else {
                step = .error("无法读取该图片，请换一张重试。")
            }
        }
    }

    // MARK: 阶段 1：自由裁选
    @ViewBuilder
    private func cropStage(media: AvatarMediaFrames) -> some View {
        VStack(spacing: 12) {
            HStack {
                Button("取消") { onCancel() }
                    .foregroundStyle(.white)
                Spacer()
                Text(media.isAnimated ? "裁选动图区域" : "裁选人物区域")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Button(isProcessingCrop ? "处理中…" : "下一步") {
                    proceedFromCrop(media: media)
                }
                .disabled(isProcessingCrop)
                .fontWeight(.semibold)
                .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)

            if let first = media.frames.first {
                FreeformCropCanvas(image: first, normRect: $freeCropRect)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack {
                Text("拖动四角或边框自由裁选")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Button("还原全图") {
                    withAnimation(.easeOut(duration: 0.2)) {
                        freeCropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
                    }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 22)
        }
    }

    private func proceedFromCrop(media: AvatarMediaFrames) {
        let normRect = freeCropRect
        isProcessingCrop = true

        Task.detached(priority: .userInitiated) {
            let maxSide = media.isAnimated ? 360 : 512
            let cropped = media.frames.map { AvatarImageCodec.crop(image: $0, normalizedRect: normRect, maxSide: maxSide) }
            let hasAlpha = cropped.first.map { AvatarImageCodec.hasTransparentPixels($0) } ?? false

            // 仅当格式本身支持透明（PNG/GIF/WebP）且确实存在透明像素时直接保存
            if media.isAlphaCapableFormat && hasAlpha {
                let outputData: Data?
                if media.isAnimated {
                    outputData = AvatarImageCodec.encodeAnimatedGIF(frames: cropped, delays: media.delays)
                } else {
                    outputData = cropped.first?.pngData()
                }
                await MainActor.run {
                    isProcessingCrop = false
                    if let outputData {
                        onComplete(outputData)
                    } else {
                        step = .error("图片编码失败，请重试。")
                    }
                }
                return
            }

            let reason: String
            if !media.isAlphaCapableFormat {
                reason = "当前图片格式不支持透明通道，已转为 PNG，需使用 MobileSAM 抠图去除背景底色。"
            } else {
                reason = "检测到该 \(media.formatName) 图片不含透明区域，需使用 MobileSAM 抠图去除背景底色。"
            }

            await MainActor.run {
                isProcessingCrop = false
                modelManager.refreshStatus()
                if modelManager.isDownloaded {
                    step = .cutout(croppedFrames: cropped, delays: media.delays, isAnimated: media.isAnimated)
                } else {
                    step = .downloadModel(croppedFrames: cropped, delays: media.delays, isAnimated: media.isAnimated, reason: reason)
                }
            }
        }
    }

    // MARK: 阶段 2：按需从 OSS 下载 MobileSAM 模型
    @ViewBuilder
    private func downloadModelStage(frames: [UIImage], delays: [Double], isAnimated: Bool, reason: String) -> some View {
        VStack(spacing: 22) {
            HStack {
                Button("取消") {
                    modelManager.cancelDownload()
                    onCancel()
                }
                .foregroundStyle(.white)
                Spacer()
                Text("下载抠图模型")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Color.clear.frame(width: 44, height: 1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)

            Spacer()

            Image(systemName: "wand.and.stars")
                .font(.system(size: 52))
                .foregroundStyle(Color.accentColor)

            Text("需要下载 MobileSAM 抠图模型")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)

            Text(reason + "\n\n模型包约 19 MB，仅首次下载，后续离线秒抠。")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.76))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            if modelManager.isDownloading {
                VStack(spacing: 10) {
                    ProgressView(value: modelManager.progress)
                        .tint(Color.accentColor)
                        .padding(.horizontal, 36)
                    Text(modelManager.statusText)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                }
            } else {
                Button {
                    downloadError = nil
                    Task {
                        do {
                            try await modelManager.downloadAndInstall()
                            step = .cutout(croppedFrames: frames, delays: delays, isAnimated: isAnimated)
                        } catch {
                            downloadError = error.localizedDescription
                        }
                    }
                } label: {
                    Text("从云端下载模型 (~19 MB)")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 32)
            }

            if let downloadError {
                Text(downloadError)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            Spacer()
        }
    }

    // MARK: 阶段 3：MobileSAM 抠图（默认一键智能抠背景，按需展开精细微调）
    @ViewBuilder
    private func cutoutStage(frames: [UIImage], delays: [Double], isAnimated: Bool) -> some View {
        VStack(spacing: 14) {
            HStack {
                Button("取消") { onCancel() }
                    .foregroundStyle(.white)
                    .disabled(isBusyCutout)
                Spacer()
                Text(isAnimated ? "去除背景（动图）" : "去除背景")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Button("完成") {
                    finalizeCutout(frames: frames, delays: delays, isAnimated: isAnimated)
                }
                .fontWeight(.semibold)
                .foregroundStyle(previewCutout != nil ? Color.accentColor : .white.opacity(0.35))
                .disabled(isBusyCutout || previewCutout == nil)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)

            Text(
                isFineTuneMode
                    ? "点击画面标记需要保留或擦除的区域"
                    : (previewCutout == nil
                        ? "点击下方「智能抠图」一键去除背景"
                        : (isAnimated ? "抠图完成，点右上角「完成」套用到全部 \(frames.count) 帧，或点「精细调整」微调" : "不满意可点击下方「精细调整」继续微调"))
            )
            .font(.caption)
            .foregroundStyle(.white.opacity(0.74))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)

            Spacer(minLength: 4)

            // 交互画布（按裁切后真实宽高比自适应，棋盘格透明底 + 实时抠图预览）
            GeometryReader { geo in
                let refImg = previewCutout ?? frames.first
                let imgW = max(refImg?.size.width ?? 1, 1)
                let imgH = max(refImg?.size.height ?? 1, 1)
                let maxW = max(120, geo.size.width - 32)
                let maxH = max(120, geo.size.height - 16)
                let fit = min(maxW / imgW, maxH / imgH)
                let dispW = imgW * fit
                let dispH = imgH * fit

                ZStack {
                    CheckerboardBackground(tileSize: 12)
                        .frame(width: dispW, height: dispH)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    if let img = refImg {
                        Image(uiImage: img)
                            .resizable()
                            .frame(width: dispW, height: dispH)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    // 仅在展开「精细调整」时显示标点
                    if isFineTuneMode {
                        ForEach(points) { pt in
                            Circle()
                                .fill(pt.isForeground ? Color.green : Color.red)
                                .frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                                .shadow(radius: 3)
                                .position(x: CGFloat(pt.x) * dispW, y: CGFloat(pt.y) * dispH)
                        }
                    }

                    if isBusyCutout {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.black.opacity(0.45))
                            .frame(width: dispW, height: dispH)
                        VStack(spacing: 10) {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(1.2)
                            if !cutoutStatus.isEmpty {
                                Text(cutoutStatus)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                }
                .frame(width: dispW, height: dispH)
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            guard isFineTuneMode, !isBusyCutout, firstEncoded != nil else { return }
                            let nx = max(0.01, min(0.99, Double(value.location.x / max(dispW, 1))))
                            let ny = max(0.01, min(0.99, Double(value.location.y / max(dispH, 1))))
                            var next = points
                            if next.count >= 9 { next.removeFirst() }
                            next.append(SAMPromptPoint(x: nx, y: ny, isForeground: isForegroundMode))
                            points = next
                            runDecodeOnly(firstFrame: frames[0], currentPoints: next)
                        }
                )
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }

            if let cutoutError {
                Text(cutoutError)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 20)
            }

            // 底部控制栏：默认简洁（一键智能抠图 + 按需展开精细调整）
            VStack(spacing: 12) {
                if !isFineTuneMode {
                    HStack(spacing: 12) {
                        Button {
                            runSmartCutout(firstFrame: frames[0])
                        } label: {
                            Label(previewCutout == nil ? "智能抠图" : "重新智能抠图", systemImage: "wand.and.stars")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.accentColor, in: Capsule())
                        }
                        .disabled(isBusyCutout || firstEncoded == nil)

                        if previewCutout != nil {
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    isFineTuneMode = true
                                }
                            } label: {
                                Label("精细调整", systemImage: "slider.horizontal.3")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 12)
                                    .background(Color.white.opacity(0.16), in: Capsule())
                            }
                            .disabled(isBusyCutout)
                        }
                    }
                    .padding(.horizontal, 20)
                } else {
                    HStack(spacing: 12) {
                        modeButton(title: "保留 (+)", selected: isForegroundMode, tint: .green) {
                            isForegroundMode = true
                        }
                        modeButton(title: "擦除 (-)", selected: !isForegroundMode, tint: .red) {
                            isForegroundMode = false
                        }
                    }
                    .padding(.horizontal, 20)

                    HStack(spacing: 22) {
                        Button {
                            guard !points.isEmpty, !isBusyCutout else { return }
                            var next = points
                            next.removeLast()
                            points = next
                            if next.isEmpty {
                                previewCutout = nil
                            } else {
                                runDecodeOnly(firstFrame: frames[0], currentPoints: next)
                            }
                        } label: {
                            Label("撤销", systemImage: "arrow.uturn.backward")
                                .font(.subheadline)
                        }
                        .disabled(points.isEmpty || isBusyCutout)

                        Button {
                            guard !isBusyCutout else { return }
                            runSmartCutout(firstFrame: frames[0])
                        } label: {
                            Label("重置", systemImage: "arrow.counterclockwise")
                                .font(.subheadline)
                        }
                        .disabled(isBusyCutout)

                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                isFineTuneMode = false
                            }
                        } label: {
                            Label("收起", systemImage: "chevron.down")
                                .font(.subheadline)
                        }
                    }
                    .foregroundStyle(.white.opacity(0.9))
                }
            }
            .padding(.bottom, 22)
        }
        .task {
            await prepareEngine(firstFrame: frames[0])
        }
    }

    @ViewBuilder
    private func modeButton(title: String, selected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? .white : .white.opacity(0.7))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(selected ? tint.opacity(0.85) : Color.white.opacity(0.12), in: Capsule())
        }
    }

    /// 仅预加载模型并编码原图特征，不在画面上自动打点，等待用户点击「智能抠图」
    private func prepareEngine(firstFrame: UIImage) async {
        isBusyCutout = true
        cutoutStatus = "正在准备智能抠图…"
        cutoutError = nil
        let encURL = modelManager.encoderURL
        let decURL = modelManager.decoderURL
        let wURL = modelManager.weightsURL

        do {
            let result: (MobileSAMEngine, SAMEncodedImage) = try await Task.detached(priority: .userInitiated) {
                let eng = try MobileSAMEngine(encoderURL: encURL, decoderURL: decURL, weightsURL: wURL)
                let encoded = try eng.encode(image: firstFrame)
                return (eng, encoded)
            }.value
            self.engine = result.0
            self.firstEncoded = result.1
            self.points = []
            self.previewCutout = nil
            self.isBusyCutout = false
            self.cutoutStatus = ""
        } catch {
            self.isBusyCutout = false
            self.cutoutStatus = ""
            self.cutoutError = "抠图初始化失败：\(error.localizedDescription)"
        }
    }

    /// 一键智能抠背景（内部使用主体中心前景提示，不向用户展示打点）
    private func runSmartCutout(firstFrame: UIImage) {
        let smartPoints = [SAMPromptPoint(x: 0.5, y: 0.5, isForeground: true)]
        points = smartPoints
        runDecodeOnly(firstFrame: firstFrame, currentPoints: smartPoints, status: "正在智能抠图…")
    }

    private func runDecodeOnly(firstFrame: UIImage, currentPoints: [SAMPromptPoint], status: String = "正在精细抠图…") {
        guard let eng = engine, let encoded = firstEncoded else { return }
        isBusyCutout = true
        cutoutStatus = status
        Task.detached(priority: .userInitiated) {
            do {
                let logits = try eng.decodeMask(encoded: encoded, points: currentPoints)
                let outImg = MobileSAMEngine.composite(image: firstFrame, logits256: logits, resizedW: encoded.resizedW, resizedH: encoded.resizedH)
                await MainActor.run {
                    self.previewCutout = outImg
                    self.isBusyCutout = false
                    self.cutoutStatus = ""
                }
            } catch {
                await MainActor.run {
                    self.isBusyCutout = false
                    self.cutoutStatus = ""
                    self.cutoutError = error.localizedDescription
                }
            }
        }
    }

    private func finalizeCutout(frames: [UIImage], delays: [Double], isAnimated: Bool) {
        if !isAnimated {
            guard let img = previewCutout, let png = img.pngData() else {
                cutoutError = "PNG 导出失败"
                return
            }
            onComplete(png)
            return
        }

        guard let eng = engine else { return }
        let finalPoints = points
        isBusyCutout = true
        cutoutStatus = "正在逐帧抠图 1 / \(frames.count)…"

        Task.detached(priority: .userInitiated) {
            var cutoutFrames: [UIImage] = []
            cutoutFrames.reserveCapacity(frames.count)

            for (idx, frame) in frames.enumerated() {
                await MainActor.run {
                    self.cutoutStatus = "正在逐帧抠图 \(idx + 1) / \(frames.count)…"
                }
                do {
                    let encoded = try eng.encode(image: frame)
                    let logits = try eng.decodeMask(encoded: encoded, points: finalPoints)
                    let out = MobileSAMEngine.composite(image: frame, logits256: logits, resizedW: encoded.resizedW, resizedH: encoded.resizedH)
                    cutoutFrames.append(out)
                } catch {
                    cutoutFrames.append(frame)
                }
            }

            await MainActor.run {
                self.cutoutStatus = "正在合成透明 GIF…"
            }
            let gifData = AvatarImageCodec.encodeAnimatedGIF(frames: cutoutFrames, delays: delays)
            await MainActor.run {
                self.isBusyCutout = false
                self.cutoutStatus = ""
                if let gifData {
                    onComplete(gifData)
                } else {
                    self.cutoutError = "透明 GIF 合成失败"
                }
            }
        }
    }
}
