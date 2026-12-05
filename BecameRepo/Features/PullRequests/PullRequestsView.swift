import SwiftUI

struct PullRequestsView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""

    private var filteredPRs: [PullRequestItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return appState.pullRequests }
        return appState.pullRequests.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.repoName.localizedCaseInsensitiveContains(query) ||
            $0.authorName.localizedCaseInsensitiveContains(query) ||
            "\($0.prNumber)".contains(query)
        }
    }

    var body: some View {
        @Bindable var state = appState

        NavigationStack {
            VStack(spacing: 0) {
                Picker("PR role", selection: $state.prRoleFilter) {
                    ForEach(PRRoleFilter.allCases) { role in
                        Text(role.label).tag(role)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Theme.Space.lg)
                .padding(.vertical, Theme.Space.sm)
                .background(Theme.Colors.surfaceDeepest)
                .overlay(alignment: .bottom) {
                    Divider().overlay(Theme.Colors.hairline)
                }

                contentBody
            }
            .background(Theme.Colors.background)
            .navigationTitle("Pull requests")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Filter pull requests")
            .refreshable {
                await appState.refreshPullRequests()
            }
            .task(id: "\(appState.prRoleFilter.rawValue):\(appState.connections.count)") {
                await appState.refreshPullRequests()
            }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch appState.prLoadState {
        case .idle, .loading:
            StateFeedbackView(
                systemImage: "arrow.triangle.pull",
                title: "Loading pull requests",
                message: "Fetching open pull requests assigned to your Bitbucket account."
            )

        case let .failed(message):
            StateFeedbackView(
                systemImage: "exclamationmark.triangle",
                title: "Could not load pull requests",
                message: message,
                actionTitle: "Retry"
            ) {
                Task { await appState.refreshPullRequests() }
            }

        case .loaded:
            if filteredPRs.isEmpty {
                StateFeedbackView(
                    systemImage: "checkmark.circle",
                    title: appState.prRoleFilter == .reviewer ? "No pull requests to review" : "No open pull requests",
                    message: appState.prRoleFilter == .reviewer
                        ? "You have no open pull requests waiting for your review."
                        : "You have no open pull requests created on your connected Bitbucket hosts."
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.Space.md) {
                        SectionHeader(
                            title: appState.prRoleFilter.label,
                            trailing: "\(filteredPRs.count)"
                        )

                        ForEach(filteredPRs) { pr in
                            NavigationLink {
                                PullRequestDetailView(pr: pr)
                            } label: {
                                prCard(pr)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Theme.Space.lg)
                    .padding(.bottom, Theme.Space.xxl)
                }
                .background(Theme.Colors.background)
            }
        }
    }

    private func prCard(_ pr: PullRequestItem) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                HStack(alignment: .top, spacing: Theme.Space.sm) {
                    KeycapBadge(text: "#\(pr.prNumber)", tone: .accent)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(pr.title)
                            .font(Theme.Fonts.bodyMedium)
                            .foregroundStyle(Theme.Colors.textPrimary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                        Text("\(pr.projectKey) / \(pr.repoName) · \(pr.authorName)")
                            .font(Theme.Fonts.meta)
                            .foregroundStyle(Theme.Colors.textMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.xs) {
                        KeycapBadge(text: pr.sourceBranch, systemImage: "arrow.triangle.branch", tone: .neutral)
                        Image(systemName: "arrow.right")
                            .font(Theme.Fonts.meta)
                            .foregroundStyle(Theme.Colors.textMuted)
                        KeycapBadge(text: pr.targetBranch, tone: .neutral)
                    }
                }

                HStack(spacing: Theme.Space.md) {
                    if pr.needsWorkCount > 0 {
                        KeycapBadge(text: "Needs work \(pr.needsWorkCount)", tone: .negative)
                    } else if pr.approvedCount > 0 {
                        KeycapBadge(text: "Approved \(pr.approvedCount)", tone: .positive)
                    } else {
                        KeycapBadge(text: "Open", tone: .neutral)
                    }

                    if pr.commentCount > 0 {
                        HStack(spacing: Theme.Space.xs) {
                            Image(systemName: "text.bubble")
                                .font(Theme.Fonts.meta)
                                .foregroundStyle(Theme.Colors.textMuted)
                            Text("\(pr.commentCount)")
                                .font(Theme.Fonts.meta.monospacedDigit())
                                .foregroundStyle(Theme.Colors.textMuted)
                        }
                    }

                    Spacer()

                    Text(pr.updatedLabel)
                        .font(Theme.Fonts.meta)
                        .foregroundStyle(Theme.Colors.textMuted)
                }
            }
        }
    }
}

#Preview("Pull Requests") {
    PullRequestsView()
        .environment(AppState())
}
