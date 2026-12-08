import SwiftUI
import WebKit

/// 缴费一卡通全屏登录弹窗页：
/// - 学号、密码、可选宿舍号（如 1-101）
/// - 密码框下方靠右提供「忘记密码」按钮，点击拉起 WebView 弹窗打开 https://gxzzgczyjsxy.mp.sinojy.cn/SL240000
struct EcardLoginView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var ecard = EcardStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var user = ""
    @State private var password = ""
    @State private var roomNo = ""
    @State private var busy = false
    @State private var errorText: String?
    @State private var showResetWeb = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("学号", text: $user)
                        .keyboardType(.numberPad)
                        .textContentType(.username)
                    SecureField("密码", text: $password)
                        .textContentType(.password)
                } header: {
                    Text("广西制造工程职业技术学院 · 缴费一卡通")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Spacer()
                            Button("忘记密码") {
                                showResetWeb = true
                            }
                            .font(.footnote.weight(.medium))
                        }
                        Text("账号密码加密保存在本机钥匙串，仅用于直连学校一卡通查询宿舍电量。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)
                }

                Section {
                    TextField("宿舍号（如 1-101，可登录后再填）", text: $roomNo)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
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
            .navigationTitle("登录缴费一卡通")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(busy)
                }
            }
            .sheet(isPresented: $showResetWeb) {
                EcardResetPasswordWebSheet(url: EcardClient.resetPasswordURL)
            }
        }
        .onAppear {
            if user.isEmpty {
                user = ecard.username.isEmpty ? (model.username ?? "") : ecard.username
            }
            if roomNo.isEmpty {
                roomNo = ecard.roomNo
            }
        }
    }

    private func submit() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            try await ecard.login(username: user, password: password, room: roomNo)
            dismiss()
        } catch {
            errorText = error.localizedDescription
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
