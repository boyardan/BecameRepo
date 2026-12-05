import SwiftUI

struct RepositoriesView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""
    @State private var showConnectSheet = false
    @State private var showSettingsSheet = false

    private var filteredRepos: [Repository] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return appState.repositories }
        return appState.repositories.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.projectKey.localizedCaseInsensitiveContains(query) ||
            $0.description.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch appState.reposState {
                case .idle, .loading:
                    StateFeedbackView(
                        systemImage: "arrow.triangle.2.circlepath",
                        title: "Loading repositories",
                        message: "Fetching repository list from your connected Bitbucket hosts."
                    )

                case let .failed(errorMessage):
                    StateFeedbackView(
                        systemImage: "wifi.slash",
                        title: "Bitbucket host unreachable",
                        message: errorMessage,
                        actionTitle: "Retry connection"
                    ) {
                        Task { await appState.refreshRepositories() }
                    }

                case .loaded:
                    if filteredRepos.isEmpty {
                        StateFeedbackView(
                            systemImage: "magnifyingglass",
                            title: "No matching repositories",
                            message: "Adjust your search filter or connect another Bitbucket host.",
                            actionTitle: "Connect Bitbucket"
                        ) {
                            showConnectSheet = true
                        }
                    } else {
                        repoList
                    }
                }
            }
            .background(Theme.Colors.background)
            .navigationTitle("Repositories")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "Filter repositories")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showConnectSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Connect Bitbucket")

                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .refreshable {
                await appState.refreshRepositories()
            }
            .sheet(isPresented: $showConnectSheet) {
                AddConnectionSheet()
            }
            .sheet(isPresented: $showSettingsSheet) {
                SettingsView()
            }
        }
    }

    private var repoList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.md) {
                if !appState.bookmarks.isEmpty {
                    SectionHeader(title: "Saved bookmarks", trailing: "\(appState.bookmarks.count)")
                    ForEach(appState.bookmarks.prefix(3)) { bookmark in
                        bookmarkRow(bookmark)
                    }
                }

                SectionHeader(title: "Connected repositories", trailing: "\(filteredRepos.count)")
                ForEach(filteredRepos) { repo in
                    repoCard(repo)
                }
            }
            .padding(.horizontal, Theme.Space.lg)
            .padding(.bottom, Theme.Space.xxl)
        }
        .background(Theme.Colors.background)
    }

    private func bookmarkRow(_ bookmark: CodeBookmark) -> some View {
        Button {
            if let repo = appState.repositories.first(where: { $0.id == bookmark.repoID }) {
                appState.activeRepo = repo
                Task { await appState.openFile(path: bookmark.filePath, jumpToLine: bookmark.lineNumber) }
            }
        } label: {
            SurfaceCard(padding: Theme.Space.md) {
                HStack(spacing: Theme.Space.md) {
                    Image(systemName: "bookmark")
                        .font(Theme.Fonts.secondary)
                        .foregroundStyle(Theme.Colors.textMuted)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(bookmark.repoName)
                            .font(Theme.Fonts.bodyMedium)
                            .foregroundStyle(Theme.Colors.textPrimary)
                        Text(bookmark.filePath)
                            .font(Theme.Fonts.meta)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    KeycapBadge(text: "L\(bookmark.lineNumber)", tone: .accent)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func repoCard(_ repo: Repository) -> some View {
        let isSelected = appState.activeRepo?.id == repo.id
        let aiAllowed = appState.isAIAllowed(for: repo)

        return Button {
            appState.openRepository(repo)
        } label: {
            SurfaceCard {
                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    HStack(alignment: .top, spacing: Theme.Space.md) {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(repo.name)
                                .font(Theme.Fonts.bodyMedium)
                                .foregroundStyle(Theme.Colors.textPrimary)
                            Text(repo.sourceLabel)
                                .font(Theme.Fonts.meta)
                                .foregroundStyle(Theme.Colors.textMuted)
                        }
                        Spacer()
                        KeycapBadge(
                            text: repo.activeBranch,
                            systemImage: "arrow.triangle.branch",
                            tone: isSelected ? .accent : .neutral
                        )
                    }

                    Text(repo.description)
                        .font(Theme.Fonts.secondary)
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .lineLimit(2)

                    HStack(spacing: Theme.Space.md) {
                        HStack(spacing: Theme.Space.sm) {
                            StatusDot(color: isSelected ? Theme.Colors.accentInk : Theme.Colors.textMuted)
                            Text(repo.language)
                                .font(Theme.Fonts.meta)
                                .foregroundStyle(Theme.Colors.textMuted)
                        }

                        if repo.commitCount > 0 {
                            Text("\(repo.commitCount) commits")
                                .font(Theme.Fonts.meta.monospacedDigit())
                                .foregroundStyle(Theme.Colors.textMuted)
                        }

                        Text(repo.updatedLabel)
                            .font(Theme.Fonts.meta)
                            .foregroundStyle(Theme.Colors.textMuted)

                        Spacer()

                        Button {
                            appState.toggleAIAllowed(for: repo)
                        } label: {
                            KeycapBadge(
                                text: aiAllowed ? "AI on" : "AI locked",
                                systemImage: aiAllowed ? "lock.open" : "lock",
                                tone: aiAllowed ? .positive : .negative
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(aiAllowed ? "Lock AI for \(repo.name)" : "Allow AI for \(repo.name)")
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .strokeBorder(isSelected ? Theme.Colors.accent.opacity(0.45) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

#Preview("Loaded") {
    RepositoriesView()
        .environment(AppState())
}
