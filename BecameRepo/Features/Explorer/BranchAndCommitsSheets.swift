import SwiftUI

struct BranchPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    let repo: Repository

    @State private var branches: [String] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView("Loading branches")
                } else {
                    ForEach(branches, id: \.self) { branch in
                        Button {
                            appState.switchBranch(branch)
                            dismiss()
                        } label: {
                            HStack {
                                KeycapBadge(
                                    text: branch,
                                    systemImage: "arrow.triangle.branch",
                                    tone: branch == repo.activeBranch ? .accent : .neutral
                                )
                                Spacer()
                                if branch == repo.activeBranch {
                                    Text("Active")
                                        .font(Theme.Fonts.meta)
                                        .foregroundStyle(Theme.Colors.accentInk)
                                }
                            }
                            .frame(minHeight: Theme.Space.touchRow)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Switch branch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                isLoading = true
                branches = (try? await appState.provider(for: repo).listBranches(
                    repo: repo,
                    connection: appState.connection(for: repo)
                )) ?? [repo.activeBranch]
                isLoading = false
            }
        }
    }
}

struct CommitHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    let repo: Repository

    @State private var commits: [CommitEntry] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    StateFeedbackView(
                        systemImage: "clock.arrow.circlepath",
                        title: "Loading commits",
                        message: "Fetching recent commits on \(repo.activeBranch)."
                    )
                } else if commits.isEmpty {
                    StateFeedbackView(
                        systemImage: "clock",
                        title: "No commits found",
                        message: "No commit history was returned for \(repo.activeBranch)."
                    )
                } else {
                    List(commits) { commit in
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(commit.message)
                                .font(Theme.Fonts.bodyMedium)
                                .foregroundStyle(Theme.Colors.textPrimary)
                            HStack(spacing: Theme.Space.sm) {
                                KeycapBadge(text: commit.shortHash, tone: .neutral)
                                Text(commit.author)
                                    .font(Theme.Fonts.meta)
                                    .foregroundStyle(Theme.Colors.textSecondary)
                                Spacer()
                                Text(commit.dateLabel)
                                    .font(Theme.Fonts.meta)
                                    .foregroundStyle(Theme.Colors.textMuted)
                            }
                        }
                        .padding(.vertical, Theme.Space.xs)
                    }
                }
            }
            .navigationTitle("Commits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                isLoading = true
                commits = (try? await appState.provider(for: repo).listCommits(
                    repo: repo,
                    branch: repo.activeBranch,
                    limit: 25,
                    connection: appState.connection(for: repo)
                )) ?? []
                isLoading = false
            }
        }
    }
}
