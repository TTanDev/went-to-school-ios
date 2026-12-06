import SwiftUI

/// 趣智校园账号登录抽屉（原生 SwiftUI Form，支持验证码登录与密码登录）
struct QuzhiLoginView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var phone = ""
    @State private var password = ""
    @State private var smsCode = ""
    @State private var isSmsMode = true
    @State private var rememberPassword = false
    @State private var savedCredential: SavedCredential.Record?
    @State private var loadedCredential = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var countdown = 0
    @State private var sendingCode = false
    @State private var countdownTask: Task<Void, Never>?
    @State private var smsTask: Task<Void, Never>?

    private var canSubmit: Bool {
        guard phone.count == 11 else { return false }
        return isSmsMode ? smsCode.count >= 4 : !password.isEmpty
    }

    private var canSend: Bool {
        !busy && !sendingCode && countdown == 0 && phone.count == 11
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("登录方式", selection: $isSmsMode) {
                        Text("验证码登录").tag(true)
                        Text("密码登录").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .disabled(busy)
                    .onChange(of: isSmsMode) { _, newValue in
                        errorText = nil
                        password = newValue ? "" : passwordForPhone
                        smsCode = ""
                    }
                }

                Section {
                    TextField("手机号", text: Binding(get: { phone }, set: updatePhone))
                        .keyboardType(.numberPad)
                        .textContentType(isSmsMode ? .telephoneNumber : .username)

                    if isSmsMode {
                        HStack {
                            TextField("验证码", text: $smsCode)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                            Button {
                                sendCode()
                            } label: {
                                Text(countdown > 0 ? "\(countdown)s" : (sendingCode ? "发送中…" : "发送验证码"))
                                    .font(.subheadline.weight(.medium))
                            }
                            .disabled(!canSend)
                        }
                    } else {
                        SecureField("密码", text: $password)
                            .textContentType(.password)
                        Toggle("记住密码", isOn: Binding(get: { rememberPassword }, set: setRememberPassword))
                            .disabled(busy)
                    }
                } footer: {
                    Text(isSmsMode
                         ? "未注册的手机号将自动创建趣智校园账号"
                         : "未设置密码请切换至手机号验证码登录；凭证保存在本机钥匙串")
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
                        submit()
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView().padding(.trailing, 6) }
                            Text(busy ? "登录中…" : "登录")
                            Spacer()
                        }
                    }
                    .disabled(busy || !canSubmit)
                }
            }
            .navigationTitle("登录趣智校园")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .onAppear {
            guard !loadedCredential else { return }
            loadedCredential = true
            if let saved = SavedCredential.load() {
                savedCredential = saved
                if phone.isEmpty {
                    phone = saved.phone
                    isSmsMode = false
                }
                if phone == saved.phone {
                    rememberPassword = true
                    if !isSmsMode && password.isEmpty { password = saved.password }
                }
            }
        }
        .onDisappear {
            countdownTask?.cancel()
            smsTask?.cancel()
            countdown = 0
            password = ""
            smsCode = ""
            savedCredential = nil
            loadedCredential = false
        }
    }

    private var passwordForPhone: String {
        guard let savedCredential, savedCredential.phone == phone else { return "" }
        return savedCredential.password
    }

    private func updatePhone(_ value: String) {
        guard !busy, phone != value else { return }
        let previousPhone = phone
        phone = value
        smsCode = ""
        let matchesSavedPhone = savedCredential?.phone == phone
        if !isSmsMode {
            if matchesSavedPhone { password = passwordForPhone }
            else if previousPhone.count == 11 { password = "" }
        }
        if savedCredential?.phone == previousPhone || matchesSavedPhone {
            rememberPassword = matchesSavedPhone
        }
    }

    private func setRememberPassword(_ enabled: Bool) {
        guard !busy else { return }
        if !enabled, savedCredential?.phone == phone {
            guard SavedCredential.clear(for: phone) else {
                errorText = "无法清除本机密码，请重试"
                return
            }
            savedCredential = nil
        }
        rememberPassword = enabled
    }

    private func sendCode() {
        guard canSend else { return }
        let requestedPhone = phone
        errorText = nil
        sendingCode = true
        smsTask = Task { @MainActor in
            defer { sendingCode = false }
            do {
                try await AuthService.sendSmsCode(phone: requestedPhone)
                guard !Task.isCancelled else { return }
                countdown = 60
                startCountdown()
            } catch {
                guard !Task.isCancelled, phone == requestedPhone, isSmsMode else { return }
                errorText = LoginFeedback.smsSendMessage(error)
            }
        }
    }

    private func startCountdown() {
        countdownTask?.cancel()
        let deadline = Date().addingTimeInterval(60)
        countdownTask = Task { @MainActor in
            while countdown > 0 {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                catch { return }
                guard !Task.isCancelled else { return }
                countdown = max(0, Int(ceil(deadline.timeIntervalSinceNow)))
            }
        }
    }

    private func submit() {
        guard !busy else { return }
        busy = true
        errorText = nil
        let submittedPhone = phone
        let submittedPassword = password
        let submittedCode = smsCode
        let submittedSmsMode = isSmsMode
        let shouldRemember = !submittedSmsMode && rememberPassword
        Task {
            defer { busy = false }
            do {
                let data = submittedSmsMode
                    ? try await AuthService.smsLogin(phone: submittedPhone, smsCode: submittedCode)
                    : try await AuthService.login(phone: submittedPhone, password: submittedPassword)
                if shouldRemember {
                    if !SavedCredential.save(.init(phone: submittedPhone, password: submittedPassword)) {
                        AppLog.shared.w("无法在本机保存趣智校园密码")
                        forgetOtherAccount(submittedPhone)
                    }
                } else {
                    forgetOtherAccount(submittedPhone)
                }
                AuthService.persist(data, phone: submittedPhone)
                AppLog.shared.i("趣智校园登录成功")
                dismiss()
            } catch {
                if submittedSmsMode { smsCode = "" } else { password = "" }
                errorText = LoginFeedback.message(error)
                AppLog.shared.e("趣智校园登录失败：\(errorText ?? "")")
            }
        }
    }

    private func forgetOtherAccount(_ submittedPhone: String) {
        if let savedCredential, savedCredential.phone != submittedPhone {
            SavedCredential.clear(for: savedCredential.phone)
        }
    }
}
