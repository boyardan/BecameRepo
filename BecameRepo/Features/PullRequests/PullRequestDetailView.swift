import SwiftUI

struct PullRequestDetailView: View {
    enum SectionTab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case files = "Files"
        case comments = "Comments"

        var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState
    let pr: PullRequestItem

    @State private var selectedSection: SectionTab = .overview
    @State private var changes: [PRFileChange] = []
    @State private var comments: [PRCommentEntry] = []
    @State private var isLoadingDetails = true
    @State private var detailError: String?

    @State private var activeDiffFile: PRFileChange?
    @State private var newCommentText = ""
    @State private var isSubmittingAction = false
    @State private var actionFeedback: String?
    @State private var isActionError = false
    @State private var isPreparingGemini = false
    @FocusState private var isCommentFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Picker("PR section", selection: $selectedSection) {
                ForEach(SectionTab.allCases) { tab in
                    Text(sectionTitle(tab)).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Theme.Space.lg)
            .padding(.vertical, Theme.Space.sm)
            .background(Theme.Colors.surfaceDeepest)
            .overlay(alignment: .bottom) {
                Divider().overlay(Theme.Colors.hairline)
            }

            if isLoadingDetails {
                StateFeedbackView(
                    systemImage: "arrow.triangle.pull",
                    title: "Loading pull request",
                    message: "Fetching changed files and review comments for #\(pr.prNumber)."
                )
            } else if let detailError {
                StateFeedbackView(
                    systemImage: "exclamationmark.triangle",
                    title: "Unable to load pull request",
                    message: detailError,
                    actionTitle: "Retry"
                ) {
                    Task { await loadDetails() }
                }
            } else {
                switch selectedSection {
                case .overview:
                    overviewTab
                case .files:
                    filesTab
                case .comments:
                    commentsTab
                }
            }
        }
        .background(Theme.Colors.background)
        .navigationTitle("#\(pr.prNumber)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { isCommentFocused = false }
            }
        }
        .sheet(item: $activeDiffFile) { file in
            PRDiffSheet(pr: pr, file: file)
        }
        .task {
            await loadDetails()
        }
    }

    private func sectionTitle(_ tab: SectionTab) -> String {
        switch tab {
        case .overview: return "Overview"
        case .files: return "Files (\(changes.count))"
        case .comments: return "Comments (\(comments.count))"
        }
    }

    private var overviewTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                SurfaceCard {
                    VStack(alignment: .leading, spacing: Theme.Space.md) {
                        Text(pr.title)
                            .font(Theme.Fonts.bodyMedium)
                            .foregroundStyle(Theme.Colors.textPrimary)

                        Text("\(pr.projectKey) / \(pr.repoName) · Opened by \(pr.authorName)")
                            .font(Theme.Fonts.meta)
                            .foregroundStyle(Theme.Colors.textSecondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Theme.Space.xs) {
                                KeycapBadge(text: pr.sourceBranch, systemImage: "arrow.triangle.branch", tone: .accent)
                                Image(systemName: "arrow.right")
                                    .font(Theme.Fonts.meta)
                                    .foregroundStyle(Theme.Colors.textMuted)
                                KeycapBadge(text: pr.targetBranch, tone: .neutral)
                            }
                        }

                        if !pr.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Divider().overlay(Theme.Colors.hairline)
                            Text(pr.description)
                                .font(Theme.Fonts.secondary)
                                .foregroundStyle(Theme.Colors.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                }

                if let actionFeedback {
                    SurfaceCard(padding: Theme.Space.md) {
                        HStack(spacing: Theme.Space.sm) {
                            StatusDot(color: isActionError ? Theme.Colors.negative : Theme.Colors.positive)
                            Text(actionFeedback)
                                .font(Theme.Fonts.secondary)
                                .foregroundStyle(isActionError ? Theme.Colors.negative : Theme.Colors.positive)
                        }
                    }
                }

                VStack(spacing: Theme.Space.sm) {
                    HStack(spacing: Theme.Space.sm) {
                        Button {
                            Task { await submitApproval(.approved) }
                        } label: {
                            Text("Approve")
                        }
                        .buttonStyle(QuietPrimaryButtonStyle(isAccent: true))
                        .disabled(isSubmittingAction)

                        Button {
                            Task { await submitApproval(.needsWork) }
                        } label: {
                            Text("Needs work")
                        }
                        .buttonStyle(QuietSecondaryButtonStyle())
                        .disabled(isSubmittingAction)
                    }

                    Button {
                        Task { await runGeminiReview() }
                    } label: {
                        HStack(spacing: Theme.Space.sm) {
                            if isPreparingGemini {
                                ProgressView()
                            } else {
                                Image(systemName: "bubble.left.and.text.bubble.right")
                            }
                            Text(isPreparingGemini ? "Loading PR diff for Gemini" : "Review PR with Gemini")
                        }
                    }
                    .buttonStyle(QuietSecondaryButtonStyle())
                    .frame(maxWidth: .infinity)
                    .disabled(isPreparingGemini)
                }

                if !pr.reviewers.isEmpty {
                    SectionHeader(title: "Reviewers", trailing: "\(pr.reviewers.count)")
                    SurfaceCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(pr.reviewers.enumerated()), id: \.element.id) { idx, reviewer in
                                HStack {
                                    Text(reviewer.displayName)
                                        .font(Theme.Fonts.body)
                                        .foregroundStyle(Theme.Colors.textPrimary)
                                    Spacer()
                                    KeycapBadge(
                                        text: reviewer.status.label,
                                        tone: reviewerTone(reviewer.status)
                                    )
                                }
                                .padding(.horizontal, Theme.Space.lg)
                                .frame(minHeight: Theme.Space.touchRow)

                                if idx < pr.reviewers.count - 1 {
                                    Divider().overlay(Theme.Colors.hairline)
                                }
                            }
                        }
                    }
                }
            }
            .padding(Theme.Space.lg)
        }
    }

    private var filesTab: some View {
        Group {
            if changes.isEmpty {
                StateFeedbackView(
                    systemImage: "doc.text",
                    title: "No file changes",
                    message: "No modified files were returned for this pull request."
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.Space.md) {
                        SectionHeader(title: "Changed files", trailing: "\(changes.count)")
                        SurfaceCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(changes.enumerated()), id: \.element.id) { idx, file in
                                    Button {
                                        activeDiffFile = file
                                    } label: {
                                        HStack(spacing: Theme.Space.md) {
                                            KeycapBadge(text: file.shortBadge, tone: changeTone(file.shortBadge))
                                            Text(file.path)
                                                .font(Theme.Fonts.code)
                                                .foregroundStyle(Theme.Colors.textPrimary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(Theme.Fonts.meta)
                                                .foregroundStyle(Theme.Colors.textMuted)
                                        }
                                        .padding(.horizontal, Theme.Space.lg)
                                        .padding(.vertical, Theme.Space.md)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if idx < changes.count - 1 {
                                        Divider().overlay(Theme.Colors.hairline)
                                    }
                                }
                            }
                        }
                    }
                    .padding(Theme.Space.lg)
                }
            }
        }
    }

    private var commentsTab: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.md) {
                if comments.isEmpty {
                    StateFeedbackView(
                        systemImage: "text.bubble",
                        title: "No comments yet",
                        message: "Add a review comment below."
                    )
                } else {
                    ForEach(comments) { entry in
                        SurfaceCard {
                            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                                HStack {
                                    Text(entry.authorName)
                                        .font(Theme.Fonts.bodyMedium)
                                        .foregroundStyle(Theme.Colors.textPrimary)
                                    Spacer()
                                    Text(entry.dateLabel)
                                        .font(Theme.Fonts.meta)
                                        .foregroundStyle(Theme.Colors.textMuted)
                                }

                                if let path = entry.filePath {
                                    let label = entry.lineNumber.map { "\((path as NSString).lastPathComponent):\($0)" } ?? path
                                    KeycapBadge(text: label, tone: .accent)
                                }

                                Text(entry.text)
                                    .font(Theme.Fonts.body)
                                    .foregroundStyle(Theme.Colors.textSecondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .padding(Theme.Space.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .onTapGesture { isCommentFocused = false }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: Theme.Space.sm) {
                TextField("Write a review comment", text: $newCommentText, axis: .vertical)
                    .font(Theme.Fonts.body)
                    .lineLimit(1...4)
                    .focused($isCommentFocused)
                    .padding(.horizontal, Theme.Space.md)
                    .padding(.vertical, Theme.Space.sm)
                    .background(Theme.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                            .strokeBorder(Theme.Colors.hairlineStrong, lineWidth: 1)
                    )

                Button {
                    Task { await postComment() }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(Theme.Fonts.bodyMedium)
                        .foregroundStyle(Theme.Colors.primaryButtonText)
                        .frame(width: 38, height: 38)
                        .background(Theme.Colors.primaryButtonFill, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Post comment")
                .disabled(isSubmittingAction || newCommentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, Theme.Space.md)
            .padding(.vertical, Theme.Space.sm)
            .background(Theme.Colors.surfaceDeepest)
            .overlay(alignment: .top) {
                Divider().overlay(Theme.Colors.hairline)
            }
        }
    }

    private func reviewerTone(_ status: PRReviewStatus) -> KeycapBadge.Tone {
        switch status {
        case .approved: return .positive
        case .needsWork: return .negative
        case .unapproved: return .neutral
        }
    }

    private func changeTone(_ badge: String) -> KeycapBadge.Tone {
        switch badge {
        case "A": return .positive
        case "D": return .negative
        default: return .accent
        }
    }

    private func loadDetails() async {
        isLoadingDetails = true
        detailError = nil
        let provider = appState.prProvider(for: pr)
        let conn = appState.connection(for: pr)

        do {
            async let fetchedChanges = provider.listPullRequestChanges(pr: pr, connection: conn)
            async let fetchedComments = provider.listPullRequestComments(pr: pr, connection: conn)
            changes = try await fetchedChanges
            comments = try await fetchedComments
        } catch {
            detailError = error.localizedDescription
        }
        isLoadingDetails = false
    }

    private func submitApproval(_ status: PRReviewStatus) async {
        isSubmittingAction = true
        actionFeedback = nil
        do {
            try await appState.prProvider(for: pr).updatePullRequestApproval(
                pr: pr,
                status: status,
                connection: appState.connection(for: pr)
            )
            isActionError = false
            actionFeedback = "Updated status to \(status.label)."
            await appState.refreshPullRequests()
        } catch {
            isActionError = true
            actionFeedback = error.localizedDescription
        }
        isSubmittingAction = false
    }

    private func postComment() async {
        let text = newCommentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSubmittingAction = true
        isCommentFocused = false
        do {
            try await appState.prProvider(for: pr).postPullRequestComment(
                pr: pr,
                text: text,
                connection: appState.connection(for: pr)
            )
            newCommentText = ""
            comments = (try? await appState.prProvider(for: pr).listPullRequestComments(
                pr: pr,
                connection: appState.connection(for: pr)
            )) ?? comments
        } catch {
            isActionError = true
            actionFeedback = error.localizedDescription
        }
        isSubmittingAction = false
    }

    private func runGeminiReview() async {
        isPreparingGemini = true
        let provider = appState.prProvider(for: pr)
        let conn = appState.connection(for: pr)
        var summaryParts: [String] = ["Changed files (\(changes.count)):"]

        for file in changes.prefix(6) where !SecretFileGuard.isRestricted(path: file.path) {
            summaryParts.append("- [\(file.shortBadge)] \(file.path)")
            if let lines = try? await provider.fetchPullRequestDiff(pr: pr, filePath: file.path, connection: conn) {
                let compact = lines.prefix(60).map { line -> String in
                    switch line.kind {
                    case .added: return "+\(line.text)"
                    case .removed: return "-\(line.text)"
                    case .hunk: return line.text
                    case .context: return " \(line.text)"
                    }
                }.joined(separator: "\n")
                if !compact.isEmpty {
                    summaryParts.append("```diff\n\(compact)\n```")
                }
            }
        }

        isPreparingGemini = false
        appState.reviewPullRequestWithGemini(pr: pr, diffSummary: summaryParts.joined(separator: "\n"))
    }
}

struct PRDiffSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    let pr: PullRequestItem
    let file: PRFileChange

    @State private var diffLines: [PRDiffLine] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    StateFeedbackView(
                        systemImage: "doc.text.magnifyingglass",
                        title: "Loading diff",
                        message: file.path
                    )
                } else if let errorMessage {
                    StateFeedbackView(
                        systemImage: "exclamationmark.triangle",
                        title: "Unable to load diff",
                        message: errorMessage
                    )
                } else if diffLines.isEmpty {
                    StateFeedbackView(
                        systemImage: "doc.text",
                        title: "No text diff available",
                        message: "This file may be binary or empty."
                    )
                } else {
                    diffCanvas
                }
            }
            .background(Theme.Colors.background)
            .navigationTitle((file.path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                isLoading = true
                errorMessage = nil
                do {
                    diffLines = try await appState.prProvider(for: pr).fetchPullRequestDiff(
                        pr: pr,
                        filePath: file.path,
                        connection: appState.connection(for: pr)
                    )
                } catch {
                    errorMessage = error.localizedDescription
                }
                isLoading = false
            }
        }
    }

    private var diffCanvas: some View {
        let normalized = diffLines.map { line in
            PRDiffLine(
                id: line.id,
                kind: line.kind,
                oldLine: line.oldLine,
                newLine: line.newLine,
                text: line.text.replacingOccurrences(of: "\t", with: "    ")
            )
        }
        let maxChars = normalized.reduce(0) { max($0, $1.text.count) }
        let width = max(360, CGFloat(maxChars) * 8.4 + 104)

        return ScrollView(.vertical) {
            ScrollView(.horizontal, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(normalized) { line in
                        HStack(alignment: .top, spacing: Theme.Space.sm) {
                            Text(line.oldLine.map(String.init) ?? "")
                                .font(Theme.Fonts.lineNumber)
                                .foregroundStyle(Theme.Colors.textMuted)
                                .frame(width: 32, alignment: .trailing)

                            Text(line.newLine.map(String.init) ?? "")
                                .font(Theme.Fonts.lineNumber)
                                .foregroundStyle(Theme.Colors.textMuted)
                                .frame(width: 32, alignment: .trailing)

                            Text(prefixSymbol(line.kind))
                                .font(Theme.Fonts.code)
                                .foregroundStyle(prefixColor(line.kind))
                                .frame(width: 12)

                            Text(line.text.isEmpty ? " " : line.text)
                                .font(Theme.Fonts.code)
                                .foregroundStyle(line.kind == .hunk ? Theme.Colors.accentInk : Theme.Colors.textPrimary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, Theme.Space.sm)
                        .padding(.vertical, 3)
                        .frame(width: width, alignment: .leading)
                        .background(rowBackground(line.kind))
                    }
                }
                .frame(width: width, alignment: .topLeading)
                .padding(.vertical, Theme.Space.sm)
            }
        }
    }

    private func prefixSymbol(_ kind: PRDiffLine.Kind) -> String {
        switch kind {
        case .added: return "+"
        case .removed: return "-"
        case .hunk: return "@"
        case .context: return " "
        }
    }

    private func prefixColor(_ kind: PRDiffLine.Kind) -> Color {
        switch kind {
        case .added: return Theme.Colors.positive
        case .removed: return Theme.Colors.negative
        case .hunk: return Theme.Colors.accentInk
        case .context: return Theme.Colors.textMuted
        }
    }

    private func rowBackground(_ kind: PRDiffLine.Kind) -> Color {
        switch kind {
        case .added: return Theme.Colors.positiveSoft
        case .removed: return Theme.Colors.negativeSoft
        case .hunk: return Theme.Colors.accentSoft
        case .context: return Color.clear
        }
    }
}
