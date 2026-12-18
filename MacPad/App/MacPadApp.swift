import Foundation
import SwiftUI

@main
struct MacPadApp: App {
    @StateObject private var appState = AppState()

    init() {
        NSSetUncaughtExceptionHandler { exception in
            let summary = "\(exception.name.rawValue): \(exception.reason ?? "unknown")"
            UserDefaults.standard.set(summary, forKey: "macpad.lastUncaughtException")
            UserDefaults.standard.synchronize()
        }
    }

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
