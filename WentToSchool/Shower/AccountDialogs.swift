import SwiftUI

// MARK: - 修改密码（纯原生 Form 弹窗）

struct ChangePasswordDialog: View {
    let currentPhone: String
    let onDismiss: () -> Void
    var onSuccess: () -> Void = {}

    /// false = 知道当前密码；true = 走短信验证码
    @State private var smsMode = false
    @State private var oldPwd = ""
    @State private var newPwd = ""
    @State private var confirmPwd = ""
    @State private var code = ""
    @State private var codeDelivered = false
    @State private var generation = Session.shared.requestGeneration
    @State private var codeRequest: Task<Void, Never>?
    @State private var sending = false
    @State private var countdown = 0
    @State private var submitting = false
    @State private var errorText: String?

    init(currentPhone: String, startsInSMS: Bool = false, onSuccess: @escaping () -> Void = {},
         onDismiss: @escaping () -> Void) {
        self.currentPhone = currentPhone
        _smsMode = State(initialValue: startsInSMS)
        self.onSuccess = onSuccess
        self.onDismiss = onDismiss
    }

    private var canSubmit: Bool {
        guard !newPwd.isEmpty, newPwd == confirmPwd else { return false }
        if smsMode {
            return codeDelivered && !code.isEmpty
        }
        return !oldPwd.isEmpty
    }

    private var canSendCode: Bool {
        !sending && !submitting && countdown == 0 && currentPhone.count == 11
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("验证方式", selection: $smsMode) {
                        Text("原密码验证").tag(false)
                        Text("短信验证").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .disabled(submitting)
                    .onChange(of: smsMode) { _, _ in
                        errorText = nil
                    }
                }

                Section {
                    if smsMode {
                        LabeledContent("当前手机号", value: currentPhone)
                        HStack {
                            TextField("验证码", text: $code)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                            Button {
                                codeRequest = Task { await sendCode() }
                            } label: {
                                Text(countdown > 0 ? "\(countdown)s" : (sending ? "发送中…" : "发送验证码"))
                                    .font(.subheadline.weight(.medium))
                            }
                            .disabled(!canSendCode)
                        }
                    } else {
                        SecureField("当前密码", text: $oldPwd)
                            .textContentType(.password)
                    }

                    SecureField("新密码", text: $newPwd)
                        .textContentType(.newPassword)
                    SecureField("确认新密码", text: $confirmPwd)
                        .textContentType(.newPassword)
                } footer: {
                    if !confirmPwd.isEmpty && newPwd != confirmPwd {
                        Text("两次输入的新密码不一致")
                            .foregroundStyle(.red)
                    } else if smsMode {
                        Text("未设置过密码或忘记原密码时，可通过当前手机号短信验证码重置")
                    }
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
                            if submitting { ProgressView().padding(.trailing, 6) }
                            Text(submitting ? "提交中…" : "确定修改")
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit || submitting)
                }
            }
            .navigationTitle("修改密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if !submitting { onDismiss() }
                    }
                    .disabled(submitting)
                }
            }
        }
        .interactiveDismissDisabled(submitting)
        .onDisappear { codeRequest?.cancel() }
    }

    private func sendCode() async {
        guard canSendCode, SessionWork.isCurrent(generation), Session.shared.telephone == currentPhone else { return }
        sending = true
        errorText = nil
        codeDelivered = false
        code = ""
        defer { sending = false }
        do {
            try await SessionWork.$generation.withValue(generation) {
                try await AuthService.sendSmsCode(phone: currentPhone, typeId: 2)
            }
            guard SessionWork.isCurrent(generation), Session.shared.telephone == currentPhone else { return }
            codeDelivered = true
            countdown = 60
            while countdown > 0 {
                try await Task.sleep(nanoseconds: 1_000_000_000)
                countdown -= 1
            }
        } catch {
            guard !Task.isCancelled, SessionWork.isCurrent(generation), smsMode else { return }
            errorText = LoginFeedback.smsSendMessage(error)
        }
    }

    private func submit() async {
        guard canSubmit, !submitting, SessionWork.isCurrent(generation),
              Session.shared.telephone == currentPhone else { return }
        guard newPwd == confirmPwd else { errorText = "两次输入的新密码不一致"; return }
        submitting = true
        errorText = nil
        defer { submitting = false }
        do {
            let enc = AuthService.encryptPassword(newPwd)
            let path = smsMode ? "/user/password/forget" : "/user/password/update"
            let form = smsMode
                ? ["password": enc, "code": code]
                : ["oldPassword": AuthService.encryptPassword(oldPwd), "password": enc]
            let tag = smsMode ? "forgetPassword" : "updatePassword"
            let raw = try await SessionWork.$generation.withValue(generation) {
                try await ApiClient.post(path, form: form, tag: tag)
            }
            guard SessionWork.isCurrent(generation) else { return }
            _ = try ApiClient.decode(EmptyData.self, from: raw, path: "changePassword")
            SavedCredential.clear(for: currentPhone)
            onSuccess()
            onDismiss()
        } catch {
            guard SessionWork.isCurrent(generation) else { return }
            errorText = LoginFeedback.message(error)
        }
    }
}

// MARK: - 更换手机号（纯原生 Form 弹窗）

struct ChangePhoneDialog: View {
    let currentPhone: String
    let onDismiss: () -> Void
    var onSuccess: () -> Void = {}

    @State private var newPhone = ""
    @State private var code = ""
    @State private var codeRecipient: String?
    @State private var generation = Session.shared.requestGeneration
    @State private var codeRequest: Task<Void, Never>?
    @State private var sending = false
    @State private var countdown = 0
    @State private var submitting = false
    @State private var errorText: String?

    private var canSubmit: Bool {
        newPhone.count == 11 && codeRecipient == newPhone && !code.isEmpty && !submitting
    }

    private var canSend: Bool {
        !sending && !submitting && countdown == 0 && newPhone.count == 11
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("当前手机号", value: currentPhone)
                }

                Section {
                    TextField("新手机号", text: Binding(get: { newPhone }, set: updateNewPhone))
                        .keyboardType(.numberPad)
                        .textContentType(.telephoneNumber)

                    HStack {
                        TextField("验证码", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                        Button {
                            codeRequest = Task { await sendCode() }
                        } label: {
                            Text(countdown > 0 ? "\(countdown)s" : (sending ? "发送中…" : "发送验证码"))
                                .font(.subheadline.weight(.medium))
                        }
                        .disabled(!canSend)
                    }
                } footer: {
                    Text("验证码将发送至新手机号")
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
                            if submitting { ProgressView().padding(.trailing, 6) }
                            Text(submitting ? "提交中…" : "确定更换")
                            Spacer()
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
            .navigationTitle("更换手机号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if !submitting { onDismiss() }
                    }
                    .disabled(submitting)
                }
            }
        }
        .interactiveDismissDisabled(submitting)
        .onDisappear { codeRequest?.cancel() }
    }

    private func updateNewPhone(_ value: String) {
        guard newPhone != value else { return }
        newPhone = value
        code = ""
        codeRecipient = nil
        errorText = nil
    }

    private func sendCode() async {
        guard canSend, SessionWork.isCurrent(generation) else { return }
        let recipient = newPhone
        sending = true
        errorText = nil
        code = ""
        codeRecipient = nil
        defer { sending = false }
        do {
            try await SessionWork.$generation.withValue(generation) {
                try await AuthService.sendSmsCode(phone: recipient, typeId: 5)
            }
            guard SessionWork.isCurrent(generation) else { return }
            if newPhone == recipient { codeRecipient = recipient }
            countdown = 60
            while countdown > 0 {
                try await Task.sleep(nanoseconds: 1_000_000_000)
                countdown -= 1
            }
        } catch {
            guard !Task.isCancelled, SessionWork.isCurrent(generation), newPhone == recipient else { return }
            errorText = LoginFeedback.smsSendMessage(error)
        }
    }

    private func submit() async {
        guard canSubmit, SessionWork.isCurrent(generation),
              Session.shared.telephone == currentPhone else { return }
        let recipient = newPhone
        let previousPhone = Session.shared.telephone
        submitting = true
        errorText = nil
        defer { submitting = false }
        do {
            let form = ["newTelephone": recipient, "code": code]
            let raw = try await SessionWork.$generation.withValue(generation) {
                try await ApiClient.post("/user/phone/update", form: form, tag: "updatePhone")
            }
            guard SessionWork.isCurrent(generation) else { return }
            _ = try ApiClient.decode(EmptyData.self, from: raw, path: "updatePhone")
            SavedCredential.clear(for: previousPhone)
            Session.shared.updateTelephone(recipient)
            onSuccess()
            onDismiss()
        } catch {
            guard SessionWork.isCurrent(generation) else { return }
            errorText = LoginFeedback.message(error)
        }
    }
}
