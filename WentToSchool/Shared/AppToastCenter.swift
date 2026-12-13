import Combine
import Foundation

/// 全局顶部气泡入口：设置页等非用水流程的提示与用水提示共用同一个气泡组件。
@MainActor
final class AppToastCenter: ObservableObject {
    static let shared = AppToastCenter()

    @Published private(set) var message: String?
    @Published private(set) var revision = UUID()

    private init() {}

    func show(_ text: String) {
        let current = UUID()
        revision = current
        message = text
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard revision == current else { return }
            message = nil
        }
    }
}
