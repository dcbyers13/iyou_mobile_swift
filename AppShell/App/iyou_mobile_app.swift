import SwiftUI
import iyou_enclave_core

@main
struct iyou_mobile_app: App {
    @State private var environment = AppEnvironment()
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some Scene {
        WindowGroup {
            VaultDashboardView()
                .environment(environment)
                .tint(environment.accentColor)
                .preferredColorScheme(environment.state.themeMode == .obsidianDark ? .dark : .light)
                .onOpenURL { url in
                    Task {
                        await environment.handleIntent(.handleScannedUri(url.absoluteString))
                    }
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                Task {
                    await environment.handleIntent(.purgeMemory)
                }
            }
        }
    }
}
