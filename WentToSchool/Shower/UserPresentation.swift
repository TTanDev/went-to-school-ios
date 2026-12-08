import SwiftUI
import Combine

@MainActor
final class UserPresentation: ObservableObject {
    enum Page: String, Identifiable {
        case log
        var id: String { rawValue }
    }
    @Published var page: Page?
}
