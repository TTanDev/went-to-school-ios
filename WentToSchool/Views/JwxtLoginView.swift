import SwiftUI
import UIKit

struct JwxtLoginView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private enum Field { case user, password }

    @State private var user = ""
    @State private var password = ""
    @State private var rememberPassword = true
    @FocusState private var focusedField: Field?
    @State private var busy = false
    @State private var loginSucceeded = false
    @State private var stageIndex = 0
    @State private var errorText: String?

    private let stageMessages = [
        "正在连接教务系统…",
        "正在验证账号并拉取课表…",
        "正在解析课程与学期信息…"
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                if busy {
                    JwxtLoginOrbitalView(
                        statusText: loginSucceeded ? "课表同步完成" : stageMessages[min(stageIndex, stageMessages.count - 1)],
                        subtitleText: loginSucceeded ? "即将进入课表" : "正在为你同步本学期教务数据",
                        succeeded: loginSucceeded
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    Form {
                        Section {
                            TextField("学号", text: $user)
                                .keyboardType(.numberPad)
                                .textContentType(.username)
                                .focused($focusedField, equals: .user)
                                .submitLabel(.next)
                                .onSubmit { focusedField = .password }
                            SecureField("密码", text: $password)
                                .textContentType(.password)
                                .focused($focusedField, equals: .password)
                                .submitLabel(.done)
                                .onSubmit {
                                    focusedField = nil
                                    if !busy && !user.isEmpty && !password.isEmpty {
                                        Task { await submit() }
                                    }
                                }
                            Toggle("记住密码", isOn: $rememberPassword)
                                .disabled(busy)
                                .onChange(of: rememberPassword) { _, enabled in
                                    if !enabled {
                                        Store.shared.clearRememberedCredential()
                                    }
                                }
                        } footer: {
                            Text("密码与喜鹊儿App的登录密码一致，若忘记密码可以打开喜鹊儿[重置密码](xiquer://)")
                                .environment(\.openURL, OpenURLAction { url in
                                    UIApplication.shared.open(url) { accepted in
                                        if !accepted {
                                            Task { @MainActor in
                                                errorText = "未检测到喜鹊儿App，请先安装后再重置密码"
                                            }
                                        }
                                    }
                                    return .handled
                                })
                        }

                        if let errorText {
                            Section {
                                Text(errorText)
                                    .foregroundStyle(.red)
                                    .font(.footnote)
                            }
                        }

                        Section {
                            Button {
                                Task { await submit() }
                            } label: {
                                HStack {
                                    Spacer()
                                    Text("登录")
                                    Spacer()
                                }
                            }
                            .disabled(busy || user.isEmpty || password.isEmpty)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.28), value: busy)
            .navigationTitle(busy ? "" : "登录教务系统")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !busy {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("完成") {
                            focusedField = nil
                            dismissKeyboard()
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .onAppear {
            if let saved = Store.shared.rememberedCredential {
                user = saved.user
                password = saved.pass
                rememberPassword = true
            } else {
                user = model.username ?? ""
                rememberPassword = true
            }
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func submit() async {
        // 先同步收起键盘并留出短暂过渡窗口，避免动效已播放但键盘还慢半拍悬在屏幕上
        let hadKeyboard = focusedField != nil
        focusedField = nil
        dismissKeyboard()
        if hadKeyboard {
            try? await Task.sleep(for: .milliseconds(160))
        }

        errorText = nil
        loginSucceeded = false
        stageIndex = 0
        withAnimation(.easeInOut(duration: 0.28)) {
            busy = true
        }
        let startedAt = Date()

        // 阶段文案推进任务：配合 3.2 秒最低展示时长，让用户清晰感知「连接 → 验证 → 解析」
        let stageTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) { stageIndex = 1 }
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) { stageIndex = 2 }
        }

        do {
            let trimmedUser = user.trimmingCharacters(in: .whitespaces)
            try await model.login(
                user: trimmedUser,
                pass: password
            )
            if rememberPassword {
                Store.shared.saveRememberedCredential(user: trimmedUser, pass: password)
            } else {
                Store.shared.clearRememberedCredential()
            }
            // 保证动画至少展示 3.2 秒，避免网络过快导致画面一闪而过
            let elapsed = Date().timeIntervalSince(startedAt)
            if elapsed < 3.2 {
                let remainMs = Int(((3.2 - elapsed) * 1000).rounded())
                try? await Task.sleep(for: .milliseconds(max(0, remainMs)))
            }
            stageTask.cancel()
            withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                loginSucceeded = true
            }
            // 等待星环圆点完整向中央图标收缩后再关闭弹窗
            try? await Task.sleep(for: .milliseconds(560))
            dismiss()
        } catch {
            stageTask.cancel()
            withAnimation(.easeInOut(duration: 0.25)) {
                busy = false
                loginSucceeded = false
                errorText = error.localizedDescription
            }
        }
    }
}

/// 96 粒子校园登录星环动效（粒子轨迹与物理推开曲线参考自 ngocdevv/icloud-sign-in-animation, MIT）：
/// - 4 层交错星轨（96 颗粒子），前 800ms 从蓝光向外绽放为 256 阶彩虹色环并切入匀速公转
/// - 最外圈 4 颗宿主圆点依次吹大成校园服务气泡（课表 / 成绩 / 考试 / 校园生活），邻近圆点物理推开并缩放避让
/// - 登录成功后，所有粒子与气泡平滑向中央图标收缩融入，中央图标切换为绿色对勾后关闭弹窗
enum CampusOrbitalTheme {
    case academic
    case quzhi
    case ecard

    var badgeSymbols: [String] {
        switch self {
        case .academic:
            return ["calendar", "chart.bar.fill", "doc.text.fill", "sparkles"]
        case .quzhi:
            return ["shower.fill", "dot.radiowaves.left.and.right", "list.bullet.rectangle.portrait.fill", "qrcode.viewfinder"]
        case .ecard:
            return ["creditcard.fill", "house.fill", "chart.xyaxis.line", "clock.arrow.2.circlepath"]
        }
    }

    var badgeColors: [CampusSignInMotion.RGB] {
        switch self {
        case .academic:
            return [
                .init(r: 22 / 255, g: 138 / 255, b: 244 / 255), // 课表 · 校园蓝
                .init(r: 99 / 255, g: 102 / 255, b: 241 / 255), // 成绩 · 靛紫
                .init(r: 245 / 255, g: 158 / 255, b: 11 / 255), // 考试 · 琥珀橙
                .init(r: 40 / 255, g: 220 / 255, b: 74 / 255)   // 校园生活 · 青绿
            ]
        case .quzhi:
            return [
                .init(r: 14 / 255, g: 165 / 255, b: 233 / 255), // 淋浴用水 · 天青蓝
                .init(r: 37 / 255, g: 99 / 255, b: 235 / 255),  // 蓝牙搜阀 · 蔚蓝
                .init(r: 16 / 255, g: 185 / 255, b: 129 / 255), // 消费账单 · 翡翠绿
                .init(r: 245 / 255, g: 158 / 255, b: 11 / 255)  // 扫码添阀 · 暖琥珀
            ]
        case .ecard:
            return [
                .init(r: 245 / 255, g: 158 / 255, b: 11 / 255), // 校园一卡通 · 琥珀橙
                .init(r: 239 / 255, g: 68 / 255, b: 68 / 255),  // 宿舍房间 · 暖珊瑚
                .init(r: 16 / 255, g: 185 / 255, b: 129 / 255), // 电量趋势 · 翡翠绿
                .init(r: 59 / 255, g: 130 / 255, b: 246 / 255)  // 定时同步 · 蔚蓝
            ]
        }
    }
}

struct JwxtLoginOrbitalView: View {
    let statusText: String
    let subtitleText: String
    let succeeded: Bool
    var theme: CampusOrbitalTheme = .academic
    var centerSymbol: String = "graduationcap.fill"
    var centerAccent: Color? = nil

    @Environment(\.colorScheme) private var scheme
    @State private var introVisible = false

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            ZStack {
                CampusSignInCanvasRepresentable(succeeded: succeeded, theme: theme)
                    .frame(width: 332, height: 332)

                // 中央主徽章（进场弹性放大 / 成功后变为绿色对勾）
                ZStack {
                    Circle()
                        .fill(
                            succeeded
                                ? Color.green.opacity(0.14)
                                : (centerAccent?.opacity(0.12) ?? (scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)))
                        )
                        .frame(width: 82, height: 82)
                    Image(systemName: succeeded ? "checkmark" : centerSymbol)
                        .font(.system(size: succeeded ? 32 : 34, weight: .bold))
                        .foregroundStyle(succeeded ? Color.green : (centerAccent ?? Color.primary))
                        .contentTransition(.symbolEffect(.replace))
                }
                .scaleEffect(succeeded ? 1.06 : (introVisible ? 1.0 : 0.45))
                .opacity(introVisible ? 1.0 : 0.0)
                .animation(.spring(response: 0.55, dampingFraction: 0.78), value: introVisible)
                .animation(.spring(response: 0.36, dampingFraction: 0.75), value: succeeded)
            }
            .frame(width: 332, height: 332)

            VStack(spacing: 8) {
                Text(statusText)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .contentTransition(.opacity)
                    .id(statusText)
                Text(subtitleText)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .onAppear { introVisible = true }
    }
}

private struct CampusSignInCanvasRepresentable: UIViewRepresentable {
    let succeeded: Bool
    let theme: CampusOrbitalTheme

    func makeUIView(context: Context) -> CampusSignInCanvasView {
        CampusSignInCanvasView(theme: theme)
    }

    func updateUIView(_ uiView: CampusSignInCanvasView, context: Context) {
        uiView.setSucceeded(succeeded)
    }

    static func dismantleUIView(_ uiView: CampusSignInCanvasView, coordinator: ()) {
        uiView.stop()
    }
}

private final class CampusSignInCanvasView: UIView {
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var playhead = 0.0
    private var succeeded = false
    private var succeededAtPlayhead: Double?
    private let theme: CampusOrbitalTheme
    private lazy var displayTarget = DisplayTarget(view: self)
    private let symbolImages: [UIImage?]

    init(theme: CampusOrbitalTheme) {
        self.theme = theme
        let cfg = UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
        self.symbolImages = theme.badgeSymbols.map { name in
            UIImage(systemName: name, withConfiguration: cfg)?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
        }
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("Use init(theme:)") }

    func setSucceeded(_ value: Bool) {
        if value && !succeeded {
            succeeded = true
            succeededAtPlayhead = playhead
        } else if !value && succeeded {
            succeeded = false
            succeededAtPlayhead = nil
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stop()
        } else {
            start()
        }
    }

    private func start() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: displayTarget, selector: #selector(DisplayTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = nil
    }

    fileprivate func advance(_ link: CADisplayLink) {
        let delta = lastTimestamp.map { (link.timestamp - $0) * 1000 } ?? (1000.0 / 60.0)
        lastTimestamp = link.timestamp
        playhead += min(32.0, max(0.0, delta))
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.clear(bounds)

        let shrinkProgress: Double = {
            guard succeeded, let sAt = succeededAtPlayhead else { return 0 }
            return CampusSignInMotion.clamp((playhead - sAt) / 460.0)
        }()
        let shrinkEase = shrinkProgress * shrinkProgress * (3.0 - 2.0 * shrinkProgress)
        let radiusFactor = max(0.0, 1.0 - shrinkEase)
        let dotFade = shrinkProgress < 0.55 ? 1.0 : max(0.0, 1.0 - (shrinkProgress - 0.55) / 0.45)
        guard dotFade > 0.01 else { return }

        let size = Double(min(bounds.width, bounds.height)) * 0.80
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let frame = CampusSignInMotion.frame(at: playhead, size: size, carrierColors: theme.badgeColors)
        let successGreen = CampusSignInMotion.RGB(r: 34.0 / 255.0, g: 197.0 / 255.0, b: 94.0 / 255.0)
        let greenMix = CampusSignInMotion.smoothstep(0.0, 0.45, shrinkProgress)

        for dot in frame.dots {
            let x = center.x + dot.x * radiusFactor
            let y = center.y + dot.y * radiusFactor
            let r = dot.radius * (0.35 + 0.65 * radiusFactor)
            let alpha = dot.opacity * dotFade
            guard alpha > 0.005, r > 0.2 else { continue }
            let c = succeeded ? dot.color.mixed(with: successGreen, progress: greenMix) : dot.color
            context.setFillColor(UIColor(red: c.r, green: c.g, blue: c.b, alpha: alpha).cgColor)
            context.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }

        let iconAlphaFactor = succeeded ? max(0.0, 1.0 - shrinkProgress * 2.4) : 1.0
        if iconAlphaFactor > 0.01 {
            let ratio = size / CampusSignInMotion.stageSize
            for (idx, icon) in frame.artwork.enumerated() where icon.opacity > 0.01 {
                guard idx < symbolImages.count, let img = symbolImages[idx] else { continue }
                let scale = icon.scale * ratio * (0.35 + 0.65 * radiusFactor)
                let drawSize = CGSize(width: img.size.width * scale, height: img.size.height * scale)
                let drawOrigin = CGPoint(
                    x: center.x + icon.x * radiusFactor - drawSize.width / 2,
                    y: center.y + icon.y * radiusFactor - drawSize.height / 2
                )
                img.draw(in: CGRect(origin: drawOrigin, size: drawSize), blendMode: .normal, alpha: icon.opacity * iconAlphaFactor)
            }
        }
    }

    private final class DisplayTarget: NSObject {
        weak var view: CampusSignInCanvasView?
        init(view: CampusSignInCanvasView) { self.view = view }
        @objc func tick(_ link: CADisplayLink) { view?.advance(link) }
    }
}

/// 96 粒子物理运动曲线引擎（基于 ngocdevv/icloud-sign-in-animation, MIT License）
enum CampusSignInMotion {
    static let stageSize = 331.0
    static let tau = Double.pi * 2
    static let iconBoxSize = 86.0
    static let restingScale = 0.182995745
    static let iconFirstStart = 800.0
    static let iconInterval = 1500.0
    static let iconDuration = 1700.0
    static let iconSymbols = ["calendar", "chart.bar.fill", "doc.text.fill", "sparkles"]

    struct RGB {
        let r: Double
        let g: Double
        let b: Double
        func mixed(with other: RGB, progress: Double) -> RGB {
            RGB(r: mix(r, other.r, progress), g: mix(g, other.g, progress), b: mix(b, other.b, progress))
        }
    }

    struct Particle {
        let angle: Double
        let radiusFactor: Double
        let dotRadiusFactor: Double
        let revealDelay: Double
    }

    struct DotFrame {
        let x: Double
        let y: Double
        let radius: Double
        let color: RGB
        let opacity: Double
    }

    struct IconFrame {
        let scale: Double
        let glyphOpacity: Double
        let opacity: Double
    }

    struct ArtworkFrame {
        let x: Double
        let y: Double
        let scale: Double
        let opacity: Double
    }

    struct Frame {
        let dots: [DotFrame]
        let artwork: [ArtworkFrame]
    }

    static let particles: [Particle] = (0..<96).map { index in
        let lane = index % 4
        let slot = index / 4
        let radii = [0.304229607, 0.346394763, 0.383635448, 0.437734139]
        let dotRadii = [0.014431017, 0.018650554, 0.017945619, 0.024984894]
        return Particle(
            angle: Double(slot) / 24 * tau + (lane % 2 == 0 ? 0 : tau / 48),
            radiusFactor: radii[lane],
            dotRadiusFactor: dotRadii[lane],
            revealDelay: Double((slot * 5 + lane * 11) % 24) / 24 * 0.42
        )
    }

    static let carrierIndices: [Int] = (0..<4).map { icon in
        let target = -Double.pi / 2 + Double(icon) * Double.pi / 4
        var closest = 3
        var closestDistance = Double.infinity
        for index in stride(from: 3, to: particles.count, by: 4) {
            let delta = particles[index].angle - target
            let distance = abs(atan2(sin(delta), cos(delta)))
            if distance < closestDistance {
                closest = index
                closestDistance = distance
            }
        }
        return closest
    }

    static let introBlue = RGB(r: 0.24, g: 0.53, b: 0.92)
    static let carrierColors = [
        RGB(r: 22 / 255, g: 138 / 255, b: 244 / 255), // 课表 · 校园蓝
        RGB(r: 99 / 255, g: 102 / 255, b: 241 / 255), // 成绩 · 靛紫
        RGB(r: 245 / 255, g: 158 / 255, b: 11 / 255), // 考试 · 琥珀橙
        RGB(r: 40 / 255, g: 220 / 255, b: 74 / 255)   // 校园生活 · 青绿
    ]
    static let colorStops: [(Double, RGB)] = [
        (0, RGB(r: 0.6481, g: 0.3644, b: 0.8077)),
        (0.12, RGB(r: 0.5204, g: 0.4438, b: 0.9178)),
        (0.25, RGB(r: 0.5047, g: 0.7263, b: 0.9175)),
        (0.38, RGB(r: 0.7629, g: 0.7879, b: 0.7529)),
        (0.5, RGB(r: 0.8747, g: 0.7479, b: 0.6191)),
        (0.62, RGB(r: 0.8898, g: 0.6237, b: 0.5132)),
        (0.75, RGB(r: 0.8345, g: 0.4229, b: 0.4616)),
        (0.87, RGB(r: 0.7759, g: 0.3873, b: 0.6345)),
        (1, RGB(r: 0.6481, g: 0.3644, b: 0.8077))
    ]
    static let colorLUT: [RGB] = (0..<256).map { index in
        let at = Double(index) / 255
        var stop = 0
        while stop < colorStops.count - 2 && at > colorStops[stop + 1].0 { stop += 1 }
        let from = colorStops[stop]
        let to = colorStops[stop + 1]
        return from.1.mixed(with: to.1, progress: (at - from.0) / (to.0 - from.0))
    }

    static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
    static func mix(_ from: Double, _ to: Double, _ progress: Double) -> Double { from + (to - from) * progress }
    static func smoothstep(_ from: Double, _ to: Double, _ value: Double) -> Double {
        let p = clamp((value - from) / (to - from))
        return p * p * (3 - 2 * p)
    }
    static func positiveModulo(_ value: Double, _ divisor: Double) -> Double {
        (value.truncatingRemainder(dividingBy: divisor) + divisor).truncatingRemainder(dividingBy: divisor)
    }
    static func track(_ value: Double, _ times: [Double], _ values: [Double]) -> Double {
        if value <= times[0] { return values[0] }
        for index in 1..<times.count where value <= times[index] {
            return mix(values[index - 1], values[index], clamp((value - times[index - 1]) / (times[index] - times[index - 1])))
        }
        return values[values.count - 1]
    }

    static func radialScale(_ ms: Double) -> Double {
        track(max(0, ms), [0, 50, 100, 150, 200, 250, 300, 350, 400, 450, 500, 550, 600, 650, 700, 750, 800],
              [0.307917, 0.317723, 0.345109, 0.385948, 0.457981, 0.543629, 0.635995, 0.7246, 0.801949, 0.864439, 0.911718, 0.945457, 0.96833, 0.983003, 0.991954, 0.997012, 1])
    }

    static func orbitRotation(_ ms: Double) -> Double {
        if ms < 800 {
            let degrees = track(max(0, ms),
                [0, 16.667, 33.333, 50, 66.667, 83.333, 100, 116.667, 135, 150, 201.7, 251.7, 301.7, 351.7, 401.7, 503.3, 553.3, 605, 656.7, 705, 753.3, 800],
                [-73.7132, -73.0679, -72.3491, -71.5324, -70.6177, -69.605, -68.4943, -67.3151, -65.8897, -64.6, -57, -47.3, -37.5, -29.5, -23.1, -13.7, -10.3, -7.4, -5, -3, -1.3, 0])
            return (degrees - 0.314) * Double.pi / 180
        }
        return -0.314 * Double.pi / 180 + (ms - 800) / 12000 * tau
    }

    static func introSize(_ progress: Double, _ lane: Int) -> Double {
        track(clamp(progress) * 800, [0, 150, 200, 250, 300, 350, 400, 500, 650, 800],
              lane >= 2 ? [0.4, 0.471, 0.532, 0.606, 0.693, 0.776, 0.843, 0.934, 0.99, 1] : [0.2, 0.227, 0.333, 0.437, 0.548, 0.654, 0.745, 0.881, 0.98, 1])
    }

    static func colorBloom(_ progress: Double) -> Double {
        track(clamp(progress) * 800, [0, 100, 150, 200, 250, 300, 350, 400, 800],
              [0.180758, 0.259296, 0.468568, 0.602909, 0.74193, 0.837831, 0.913511, 0.997463, 1])
    }

    static func entrance(_ progress: Double, _ delay: Double, _ lane: Int) -> Double {
        let contrast = mix(0.7, 1, smoothstep(0, 0.25, clamp(progress)))
        if lane % 2 == 1 { return contrast }
        let start = max(0, delay) * 2 / 3
        return contrast * smoothstep(start, start + 0.04, clamp(progress))
    }

    static func iconFrame(_ ms: Double, _ index: Int) -> IconFrame {
        let first = iconFirstStart + Double(index) * iconInterval
        let hidden = IconFrame(scale: restingScale, glyphOpacity: 0, opacity: 0)
        if ms < first { return hidden }
        let local = positiveModulo(ms - first, iconInterval * 4)
        if local > iconDuration { return hidden }
        let morph = track(local, [0, 36.7, 101.7, 168.3, 233.3, 401.7, 900, 1203.3, 1403.3, 1505, 1538.3, 1591.7, 1690, 1700],
                          [0, 0.114, 0.531, 0.91, 0.995, 0.916, 0.9, 0.812, 0.663, 0.541, 0.487, 0.395, 0.092, 0])
        let scale = mix(restingScale, 1.04, morph)
        return IconFrame(scale: scale, glyphOpacity: smoothstep(restingScale, restingScale + 0.3, scale),
                         opacity: smoothstep(0, 150, local) * (1 - smoothstep(1400, 1700, local)))
    }

    static func carrierResponse(_ particleIndex: Int, _ carrierIndex: Int, _ strength: Double, _ ratio: Double) -> (radial: Double, tangential: Double, scale: Double) {
        let strength = clamp(strength)
        let lane = particleIndex % 4
        let delta = particles[particleIndex].angle - particles[carrierIndex].angle
        let angle = atan2(sin(delta), cos(delta))
        let magnitude = abs(angle)
        let halfStep = Double.pi / 24
        let fullStep = Double.pi / 12
        let direction = angle < 0 ? -1.0 : 1.0
        var radial = 0.0
        var tangential = 0.0
        var scale = 1.0
        if lane == 0 && abs(magnitude - halfStep) <= 0.001 {
            radial = -17.4; tangential = direction * 15.1; scale = 0.735
        } else if lane == 0 && abs(magnitude - halfStep * 3) <= 0.001 {
            radial = -9.6; tangential = direction * 11.2; scale = 0.738
        } else if lane == 1 && magnitude <= 0.001 {
            radial = -81.6; scale = 0.75
        } else if lane == 1 && abs(magnitude - fullStep) <= 0.001 {
            radial = -21.2; tangential = direction * 22.6; scale = 0.75
        } else if lane == 2 && abs(magnitude - halfStep) <= 0.001 {
            radial = 33.2; tangential = direction * 120.9; scale = 0.75
        } else if lane == 3 && abs(magnitude - fullStep) <= 0.001 {
            radial = 43.1; tangential = direction * 45.2; scale = 0.7
        }
        return (radial / 3 * ratio * strength, tangential / 3 * ratio * strength, 1 - (1 - scale) * strength)
    }

    static func frame(at ms: Double, size: Double = stageSize, carrierColors customCarrierColors: [RGB] = carrierColors) -> Frame {
        let progress = clamp(ms / 800)
        let rotation = orbitRotation(ms)
        let radial = radialScale(ms)
        let ratio = size / stageSize
        let bloom = colorBloom(progress)
        let icons = (0..<4).map { iconFrame(ms, $0) }
        let dots = particles.enumerated().map { index, particle -> DotFrame in
            let angle = particle.angle + rotation
            let orbit = size * particle.radiusFactor * radial
            var x = cos(angle) * orbit
            var y = sin(angle) * orbit
            var scale = 1.0
            for icon in 0..<4 {
                let strength = clamp((icons[icon].scale - restingScale) / (1.04 - restingScale))
                let response = carrierResponse(index, carrierIndices[icon], strength, ratio)
                x += cos(angle) * response.radial - sin(angle) * response.tangential
                y += sin(angle) * response.radial + cos(angle) * response.tangential
                scale = min(scale, response.scale)
            }
            var radius = size * particle.dotRadiusFactor * introSize(progress, index % 4) * scale
            let lutIndex = min(255, Int(floor(positiveModulo(atan2(y, x), tau) / tau * 255)))
            var color = introBlue.mixed(with: colorLUT[lutIndex], progress: bloom)
            var opacity = entrance(progress, particle.revealDelay, index % 4) * 0.96
            if let icon = carrierIndices.firstIndex(of: index), ms >= iconFirstStart + Double(icon) * iconInterval {
                radius = max(radius, iconBoxSize * ratio * max(0, icons[icon].scale) / 2)
                color = color.mixed(with: customCarrierColors[icon], progress: icons[icon].glyphOpacity)
                opacity = max(opacity, icons[icon].opacity * 0.96)
            }
            return DotFrame(x: x, y: y, radius: radius, color: color, opacity: opacity)
        }
        let artwork = (0..<4).map { index -> ArtworkFrame in
            let particle = particles[carrierIndices[index]]
            let angle = particle.angle + rotation
            let orbit = size * particle.radiusFactor * radial
            return ArtworkFrame(x: cos(angle) * orbit, y: sin(angle) * orbit,
                                scale: icons[index].scale, opacity: icons[index].glyphOpacity)
        }
        return Frame(dots: dots, artwork: artwork)
    }
}
