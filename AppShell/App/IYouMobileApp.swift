import SwiftUI
import IYouEnclaveCore

@main
struct IYouMobileApp: App {
    @State private var environment = AppEnvironment()
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some Scene {
        WindowGroup {
            VaultDashboardView()
                .environment(environment)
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
