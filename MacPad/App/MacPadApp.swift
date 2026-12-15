import SwiftUI

@main
struct MacPadApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            SidebarRootView()
                .environmentObject(appState)
                .onOpenURL { _ in
                    appState.jitCoordinator.refreshDiagnostics()
                }
        }
    }
}
