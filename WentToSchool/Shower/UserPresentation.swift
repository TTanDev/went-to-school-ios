import SwiftUI
import Combine

@MainActor
final class UserPresentation: ObservableObject {
    enum Page: String, Identifiable {
        case background, log
        var id: String { rawValue }
    }
    /// 只保留仍在使用的表单：换手机号 / 改密码。
    /// 使用码、选择寝室、退出确认都已从「我的」页移除（退出走 `UserScreenView` 的原生 alert）。
    enum Dialog: String, Identifiable {
        case phone, password
        var id: String { rawValue }
    }
    @Published var page: Page?
    @Published var dialog: Dialog?
}
