import SwiftUI

@main
struct BecameRepoApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appState)
                .task {
                    if appState.hasGeminiAPIKey {
                        await appState.refreshGeminiModels()
                    }
                    if !appState.connections.isEmpty {
                        await appState.refreshRepositories()
                    }
                }
        }
    }
}
