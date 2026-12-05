import SwiftUI

struct ExplorerView: View {
    @Environment(AppState.self) private var appState
    @State private var nodesState: LoadState<[RepoFileNode]> = .idle
    @State private var searchText = ""
    @State private var searchHits: [CodeSearchMatch] = []
    @State private var isSearchingCode = false
    @State private var showBranchesSheet = false
    @State private var showCommitsSheet = false

    var body: some View {
        NavigationStack {
            Group {
                if let repo = appState.activeRepo {
                    content(for: repo)
                } else {
                    StateFeedbackView(
                        systemImage: "folder",
                        title: "No repository selected",
                        message: "Choose a repository from the Repos tab to browse its file tree."
                    )
                }
            }
            .background(Theme.Colors.background)
            .navigationTitle(appState.activeRepo?.name ?? "Files")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Search files or code")
            .onChange(of: searchText) { _, newValue in
                Task { await runCodeSearch(query: newValue) }
            }
            .toolbar {
                if let repo = appState.activeRepo {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            showCommitsSheet = true
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                        .accessibilityLabel("Commit history")

                        Button {
                            showBranchesSheet = true
                        } label: {
                            KeycapBadge(text: repo.activeBranch, systemImage: "arrow.triangle.branch", tone: .neutral)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Switch branch")
                    }
                }
            }
            .sheet(isPresented: $showBranchesSheet) {
                if let repo = appState.activeRepo {
                    BranchPickerSheet(repo: repo)
                }
            }
            .sheet(isPresented: $showCommitsSheet) {
                if let repo = appState.activeRepo {
                    CommitHistorySheet(repo: repo)
                }
            }
            .task(id: "\(appState.activeRepo?.id ?? ""):\(appState.activeRepo?.activeBranch ?? ""):\(appState.activeDirectoryPath)") {
                await loadCurrentDirectory()
            }
        }
    }

    @ViewBuilder
    private func content(for repo: Repository) -> some View {
        let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSearch.isEmpty {
            searchResultsList(query: trimmedSearch)
        } else {
            switch nodesState {
            case .idle, .loading:
                StateFeedbackView(
                    systemImage: "folder",
                    title: "Loading file tree",
                    message: "Reading \(repo.activeBranch) on \(repo.name)."
                )
            case let .failed(error):
                StateFeedbackView(
                    systemImage: "exclamationmark.triangle",
                    title: "Unable to load files",
                    message: error,
                    actionTitle: "Retry"
                ) {
                    Task { await loadCurrentDirectory() }
                }
            case let .loaded(nodes):
                if nodes.isEmpty {
                    StateFeedbackView(
                        systemImage: "doc.text",
                        title: "Empty directory",
                        message: "No files found at this path on \(repo.activeBranch)."
                    )
                } else {
                    directoryView(nodes: nodes)
                }
            }
        }
    }

    private func directoryView(nodes: [RepoFileNode]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.md) {
                if !appState.activeDirectoryPath.isEmpty {
                    breadcrumbBar
                }

                SectionHeader(
                    title: appState.activeDirectoryPath.isEmpty ? "Repository root" : appState.activeDirectoryPath,
                    trailing: "\(nodes.count)"
                )

                SurfaceCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                            Button {
                                handleTap(node)
                            } label: {
                                HStack(spacing: Theme.Space.md) {
                                    Image(systemName: node.isDirectory ? "folder" : "doc.text")
                                        .font(Theme.Fonts.body)
                                        .foregroundStyle(node.isDirectory ? Theme.Colors.accentInk : Theme.Colors.textMuted)
                                        .frame(width: 20)

                                    Text(node.name)
                                        .font(Theme.Fonts.body)
                                        .foregroundStyle(Theme.Colors.textPrimary)
                                        .lineLimit(1)

                                    Spacer()

                                    if let count = node.lineCount {
                                        Text("\(count)L")
                                            .font(Theme.Fonts.meta.monospacedDigit())
                                            .foregroundStyle(Theme.Colors.textMuted)
                                    } else if node.isDirectory {
                                        Image(systemName: "chevron.right")
                                            .font(Theme.Fonts.meta)
                                            .foregroundStyle(Theme.Colors.textMuted)
                                    }
                                }
                                .padding(.horizontal, Theme.Space.lg)
                                .frame(minHeight: Theme.Space.touchRow)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if index < nodes.count - 1 {
                                Divider().overlay(Theme.Colors.hairline)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.Space.lg)
            .padding(.bottom, Theme.Space.xxl)
        }
        .background(Theme.Colors.background)
    }

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.xs) {
                Button {
                    appState.activeDirectoryPath = ""
                } label: {
                    KeycapBadge(text: "root", tone: .neutral)
                }
                .buttonStyle(.plain)

                let segments = appState.activeDirectoryPath.split(separator: "/").map(String.init)
                ForEach(Array(segments.enumerated()), id: \.offset) { idx, segment in
                    Image(systemName: "chevron.right")
                        .font(Theme.Fonts.meta)
                        .foregroundStyle(Theme.Colors.textMuted)
                    let targetPath = segments.prefix(idx + 1).joined(separator: "/")
                    Button {
                        appState.activeDirectoryPath = targetPath
                    } label: {
                        KeycapBadge(text: segment, tone: idx == segments.count - 1 ? .accent : .neutral)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, Theme.Space.sm)
        }
    }

    private func searchResultsList(query: String) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(
                    title: isSearchingCode ? "Searching repository" : "Matches for \"\(query)\"",
                    trailing: "\(searchHits.count)"
                )

                if searchHits.isEmpty && !isSearchingCode {
                    StateFeedbackView(
                        systemImage: "magnifyingglass",
                        title: "No code matches",
                        message: "Try a shorter symbol name or filename."
                    )
                } else {
                    ForEach(searchHits) { hit in
                        Button {
                            Task { await appState.openFile(path: hit.path, jumpToLine: hit.lineNumber) }
                        } label: {
                            SurfaceCard(padding: Theme.Space.md) {
                                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                    HStack {
                                        Text(hit.path)
                                            .font(Theme.Fonts.meta)
                                            .foregroundStyle(Theme.Colors.textSecondary)
                                            .lineLimit(1)
                                        Spacer()
                                        KeycapBadge(text: "L\(hit.lineNumber)", tone: .accent)
                                    }
                                    Text(hit.snippet)
                                        .font(Theme.Fonts.code)
                                        .foregroundStyle(Theme.Colors.textPrimary)
                                        .lineLimit(2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, Theme.Space.lg)
            .padding(.bottom, Theme.Space.xxl)
        }
    }

    private func handleTap(_ node: RepoFileNode) {
        if node.isDirectory {
            appState.activeDirectoryPath = node.path
        } else {
            Task { await appState.openFile(path: node.path, jumpToLine: nil) }
        }
    }

    private func loadCurrentDirectory() async {
        guard let repo = appState.activeRepo else { return }
        nodesState = .loading
        do {
            let nodes = try await appState.provider(for: repo).listFiles(
                repo: repo,
                branch: repo.activeBranch,
                directoryPath: appState.activeDirectoryPath,
                connection: appState.connection(for: repo)
            )
            nodesState = .loaded(nodes)
        } catch {
            nodesState = .failed(error.localizedDescription)
        }
    }

    private func runCodeSearch(query: String) async {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2, let repo = appState.activeRepo else {
            searchHits = []
            return
        }
        isSearchingCode = true
        searchHits = (try? await appState.provider(for: repo).searchCode(
            repo: repo,
            branch: repo.activeBranch,
            query: clean,
            connection: appState.connection(for: repo)
        )) ?? []
        isSearchingCode = false
    }
}

#Preview("Explorer") {
    ExplorerView()
        .environment(AppState())
}
