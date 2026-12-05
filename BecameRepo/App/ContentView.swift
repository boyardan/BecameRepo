import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState

        TabView(selection: $state.selectedTab) {
            RepositoriesView()
                .tabItem {
                    Label("Repos", systemImage: "books.vertical")
                }
                .tag(MainTab.repos)

            ExplorerView()
                .tabItem {
                    Label("Files", systemImage: "folder")
                }
                .tag(MainTab.files)

            CodeReaderView()
                .tabItem {
                    Label("Code", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .tag(MainTab.code)

            PullRequestsView()
                .tabItem {
                    Label("PRs", systemImage: "arrow.triangle.pull")
                }
                .tag(MainTab.pullRequests)

            AgentView()
                .tabItem {
                    Label("Agent", systemImage: "bubble.left.and.text.bubble.right")
                }
                .tag(MainTab.agent)
        }
        .tint(Theme.Colors.accentInk)
        .preferredColorScheme(appState.appearance.colorScheme)
    }
}

#Preview("Dark") {
    ContentView()
        .environment(AppState())
}
