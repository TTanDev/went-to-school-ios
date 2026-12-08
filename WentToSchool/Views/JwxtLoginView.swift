import SwiftUI
import UIKit

struct JwxtLoginView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var user = ""
    @State private var password = ""
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("学号", text: $user)
                        .keyboardType(.numberPad)
                        .textContentType(.username)
                    SecureField("密码", text: $password)
                        .textContentType(.password)
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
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
                        Text("账号密码保存在本机钥匙串，用于获取课表与学业成绩")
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
                            if busy { ProgressView().padding(.trailing, 6) }
                            Text(busy ? "登录中…" : "登录")
                            Spacer()
                        }
                    }
                    .disabled(busy || user.isEmpty || password.isEmpty)
                }
            }
            .navigationTitle("登录教务系统")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .onAppear { user = model.username ?? "" }
    }

    private func submit() async {
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            try await model.login(user: user.trimmingCharacters(in: .whitespaces),
                                  pass: password)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
