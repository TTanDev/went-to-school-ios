import SwiftUI

@main
struct WentToSchoolApp: App {
    @StateObject private var academic = AppModel()

    init() {
        AppLog.shared.i("App 启动")
        AppNotifications.shared.configure()
        MobileSAMModel.removeLegacyDownloadedModel()
    }

    var body: some Scene {
        WindowGroup {
            MainRootView()
                .environmentObject(academic)
                .preferredColorScheme(academic.appearance.colorScheme)
                .onOpenURL { WidgetBridge.shared.receive($0) }
        }
    }
}
