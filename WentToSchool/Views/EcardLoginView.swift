import SwiftUI
import UIKit
import WebKit

/// 缴费一卡通全屏页：
/// - 顶部「登录查询 / 免登录」分页切换，切换即切换查询方式
/// - 登录查询：学号、密码、可选宿舍号（如 1-101），密码框下方靠右提供「忘记密码」按钮
/// - 免登录：获取公共查询接口后输入宿舍号即可查询，只支持手动刷新
struct EcardLoginView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var ecard = EcardStore.shared
    @Environment(\.dismiss) private var dismiss

    /// 指定进入时落在哪个分页；为 nil 时沿用上次的选择（「查询方式」入口）
    let initialMode: EcardQueryMode?
    /// 作为常规三级页 push 进导航栈时为 true，不套外层 NavigationStack 也不显示「取消」按钮
    var embeddedInNavigation: Bool = false

    private enum Field { case user, password, room }

    @State private var user = ""
    @State private var password = ""
    @State private var roomNo = ""
    @FocusState private var focusedField: Field?
    @State private var busy = false
    @State private var loginSucceeded = false
    @State private var stageIndex = 0
    @State private var errorText: String?
    @State private var endpointText: String?
    @State private var showResetWeb = false
    @State private var showEcardLogout = false
    @State private var mode: EcardQueryMode = .login
    @State private var now = Date()

    private let stageMessages = [
        "正在连接缴费一卡通…",
        "正在验证学号与登录态…",
        "正在同步宿舍电费信息…"
    ]

    private var coolingDown: Bool {
        (ecard.quotaCooldownUntil ?? .distantPast) > now
    }

    var body: some View {
        Group {
            if embeddedInNavigation {
                contentBody
            } else {
                NavigationStack {
                    contentBody
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .onAppear {
            mode = initialMode ?? ecard.queryMode
            if user.isEmpty {
                user = ecard.username.isEmpty ? (model.username ?? "") : ecard.username
            }
            if password.isEmpty {
                password = ecard.savedPassword
            }
            if roomNo.isEmpty {
                roomNo = ecard.roomNo
            }
        }
        .task(id: mode) {
            guard mode == .publicQuery else { return }
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private var contentBody: some View {
        ZStack {
            if busy {
                JwxtLoginOrbitalView(
                    statusText: loginSucceeded ? "登录成功" : stageMessages[min(stageIndex, stageMessages.count - 1)],
                    subtitleText: loginSucceeded ? "即将返回宿舍电费" : "正在为你直连学校缴费一卡通",
                    succeeded: loginSucceeded,
                    theme: .ecard,
                    centerSymbol: "bolt.fill",
                    centerAccent: Color(red: 245 / 255, green: 158 / 255, blue: 11 / 255)
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                Form {
                    Section {
                        Picker("查询方式", selection: $mode) {
                            Text("登录查询").tag(EcardQueryMode.login)
                            Text("免登录").tag(EcardQueryMode.publicQuery)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: mode) { _, newValue in
                            // 切到「免登录」= 选择免登录方式；
                            // 切到「登录查询」只有已登录时才切回登录查询，未登录时不动当前查询方式
                            if newValue == .publicQuery {
                                ecard.setQueryMode(.publicQuery)
                            } else if ecard.isLoggedIn {
                                ecard.setQueryMode(.login)
                            }
                            errorText = nil
                            endpointText = nil
                        }
                    }

                    if mode == .login {
                        loginSections
                    } else {
                        publicSections
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.28), value: busy)
        .navigationTitle(busy ? "" : "缴费一卡通")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(embeddedInNavigation && busy)
        .toolbar {
            if !busy {
                if !embeddedInNavigation {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                            .disabled(busy || ecard.loading)
                    }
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
        .sheet(isPresented: $showResetWeb) {
            EcardResetPasswordWebSheet(url: EcardClient.resetPasswordURL)
        }
        .alert("退出缴费一卡通", isPresented: $showEcardLogout) {
            Button("退出", role: .destructive) {
                ecard.logout()
                user = ""
                password = ""
                roomNo = ""
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会同时清除本机保存的一卡通账号密码及宿舍电量缓存")
        }
    }

    // MARK: - 登录查询

    @ViewBuilder
    private var loginSections: some View {
        Section {
            TextField("学号", text: $user)
                .keyboardType(.numberPad)
                .textContentType(.username)
                .focused($focusedField, equals: .user)
            SecureField("密码", text: $password)
                .textContentType(.password)
                .focused($focusedField, equals: .password)
        } header: {
            Text("广西制造工程职业技术学院 · 缴费一卡通")
        } footer: {
            HStack {
                Spacer()
                Button("忘记密码") {
                    showResetWeb = true
                }
                .font(.footnote.weight(.medium))
            }
            .padding(.top, 2)
        }

        Section {
            TextField("宿舍号（如 1-101，可登录后再填）", text: $roomNo)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .room)
        } header: {
            Text("宿舍信息")
        }

        if let errorText {
            Section {
                Text(errorText)
                    .foregroundStyle(.red)
                    .font(.footnote)
            }
        }

        Section {
            if showsLogout {
                Button(role: .destructive) {
                    showEcardLogout = true
                } label: {
                    HStack {
                        Spacer()
                        Text("退出缴费一卡通系统")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
            } else {
                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView().padding(.trailing, 6) }
                        Text(busy ? "登录中…" : "登录缴费一卡通系统")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(busy || user.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
            }
        }
    }

    /// 学号 / 密码 / 宿舍号任意一项被改过，就说明用户想重新登录
    private var credentialsChanged: Bool {
        user.trimmingCharacters(in: .whitespacesAndNewlines) != ecard.username
            || password != ecard.savedPassword
            || roomNo.trimmingCharacters(in: .whitespacesAndNewlines) != ecard.roomNo
    }

    private var showsLogout: Bool { ecard.isLoggedIn && !credentialsChanged }

    // MARK: - 免登录

    @ViewBuilder
    private var publicSections: some View {
        Section {
            Button {
                Task {
                    endpointText = await ecard.preparePublicEndpoint() ? "已获取到可用查询端点" : nil
                }
            } label: {
                HStack {
                    Text("获取接口")
                    Spacer()
                    if ecard.loading { ProgressView() }
                }
            }
            .disabled(ecard.loading)

            if let endpointText {
                Text(endpointText)
                    .font(.footnote)
                    .foregroundStyle(.green)
            }
        } header: {
            Text("免登录公共查询")
        }

        Section {
            TextField("宿舍号（如 1-101）", text: $roomNo)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("宿舍信息")
        }

        if let message = ecard.errorMessage {
            Section {
                Text(message)
                    .foregroundStyle(.red)
                    .font(.footnote)
            }
        }

        Section {
            Button {
                Task { await ecard.updateRoomAndQuery(roomNo) }
            } label: {
                HStack {
                    Spacer()
                    if ecard.loading { ProgressView().padding(.trailing, 6) }
                    Text(coolingDown ? "查询人数过多，请稍后再试" : "查询电量")
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(ecard.loading || coolingDown || roomNo.trimmingCharacters(in: .whitespaces).isEmpty)
        }

        resultSection
    }

    @ViewBuilder
    private var resultSection: some View {
        if let reading = ecard.reading {
            Section("查询结果") {
                VStack(alignment: .leading, spacing: 4) {
                    Text(reading.roomDisplayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .bottom, spacing: 6) {
                        Text(reading.remainingText)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        if let delta = ecard.deltaText {
                            Text(delta)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("上次查询：\(reading.updatedAt.formatted(.dateTime.month().day().hour().minute()))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func submit() async {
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

        let stageTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) { stageIndex = 1 }
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) { stageIndex = 2 }
        }

        do {
            try await ecard.login(username: user, password: password, room: roomNo)
            password = ecard.savedPassword
            let elapsed = Date().timeIntervalSince(startedAt)
            if elapsed < 3.2 {
                let remainMs = Int(((3.2 - elapsed) * 1000).rounded())
                try? await Task.sleep(for: .milliseconds(max(0, remainMs)))
            }
            stageTask.cancel()
            withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                loginSucceeded = true
            }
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

/// 密码重置 WebView 弹窗：加载学校一卡通重置密码页（SL240000）
struct EcardResetPasswordWebSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                EcardWebViewRepresentable(url: url, isLoading: $isLoading)
                    .ignoresSafeArea(edges: .bottom)
                if isLoading {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                }
            }
            .navigationTitle("重置一卡通密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private struct EcardWebViewRepresentable: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool

    func makeCoordinator() -> Coordinator { Coordinator(isLoading: $isLoading) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var isLoading: Bool
        init(isLoading: Binding<Bool>) { _isLoading = isLoading }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }
    }
}
