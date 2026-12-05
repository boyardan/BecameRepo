import SwiftUI

struct AgentView: View {
    @Environment(AppState.self) private var appState
    @State private var promptInput = ""
    @State private var showSettingsSheet = false
    @FocusState private var isComposerFocused: Bool

    private let starterPrompts = [
        "Trace how auth tokens are validated",
        "Where are retry timeouts configured",
        "Summarize this repository structure"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let repo = appState.activeRepo {
                    contextStrip(for: repo)
                    if !appState.isAIAllowed(for: repo) {
                        lockedBanner(for: repo)
                    }
                    conversationBody(for: repo)
                } else {
                    StateFeedbackView(
                        systemImage: "bubble.left.and.text.bubble.right",
                        title: "No repository active",
                        message: "Select a repository from the Repos tab before asking Gemini."
                    )
                }
            }
            .background(Theme.Colors.background)
            .navigationTitle("Gemini Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        appState.agentMessages.removeAll()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Clear conversation")
                    .disabled(appState.agentMessages.isEmpty || appState.isAgentRunning)

                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Agent settings")
                }

                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        isComposerFocused = false
                    }
                }
            }
            .sheet(isPresented: $showSettingsSheet) {
                SettingsView()
            }
        }
    }

    private func contextStrip(for repo: Repository) -> some View {
        let allowed = appState.isAIAllowed(for: repo)

        return HStack(spacing: Theme.Space.sm) {
            StatusDot(color: allowed ? Theme.Colors.positive : Theme.Colors.negative)
            KeycapBadge(text: repo.name, tone: .neutral)
            if let path = appState.activeFilePath {
                KeycapBadge(text: (path as NSString).lastPathComponent, tone: .accent)
            }
            Spacer()
            Text(appState.hasGeminiAPIKey ? appState.selectedModelID : "Preview")
                .font(Theme.Fonts.meta)
                .foregroundStyle(Theme.Colors.textMuted)
                .lineLimit(1)
        }
        .padding(.horizontal, Theme.Space.lg)
        .padding(.vertical, Theme.Space.sm)
        .background(Theme.Colors.surfaceDeepest)
        .overlay(alignment: .bottom) {
            Divider().overlay(Theme.Colors.hairline)
        }
    }

    private func lockedBanner(for repo: Repository) -> some View {
        SurfaceCard(padding: Theme.Space.md) {
            HStack(alignment: .top, spacing: Theme.Space.md) {
                Image(systemName: "lock")
                    .font(Theme.Fonts.body)
                    .foregroundStyle(Theme.Colors.negative)
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text("AI access locked for \(repo.name)")
                        .font(Theme.Fonts.bodyMedium)
                        .foregroundStyle(Theme.Colors.textPrimary)
                    Text("Unlock AI on the Repos tab if this repository is approved for Gemini.")
                        .font(Theme.Fonts.secondary)
                        .foregroundStyle(Theme.Colors.textSecondary)
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.Colors.negative.opacity(0.35), lineWidth: 1)
        )
        .padding(.horizontal, Theme.Space.lg)
        .padding(.top, Theme.Space.md)
    }

    private func conversationBody(for repo: Repository) -> some View {
        let allowed = appState.isAIAllowed(for: repo)

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.lg) {
                    if appState.agentMessages.isEmpty && !appState.isAgentRunning {
                        emptyThreadView(for: repo)
                    } else {
                        ForEach(appState.agentMessages) { message in
                            messageView(message)
                                .id(message.id)
                        }
                    }

                    if appState.isAgentRunning {
                        liveTracePanel(steps: appState.activeTraces)
                            .id("live-trace")
                    }
                }
                .padding(Theme.Space.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture {
                isComposerFocused = false
            }
            .onChange(of: appState.agentMessages.count) { _, _ in
                if let last = appState.agentMessages.last {
                    withAnimation(Theme.Motion.panel) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    if allowed && appState.agentMessages.isEmpty {
                        promptSuggestionsRow
                    }
                    composerBar(allowed: allowed)
                }
            }
        }
    }

    private func emptyThreadView(for repo: Repository) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            SurfaceCard {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("Inspect \(repo.name)")
                        .font(Theme.Fonts.bodyMedium)
                        .foregroundStyle(Theme.Colors.textPrimary)
                    Text("Gemini uses read-only tools (list_files, search_code, read_file, list_commits) on branch \(repo.activeBranch) and cites source lines you can tap.")
                        .font(Theme.Fonts.secondary)
                        .foregroundStyle(Theme.Colors.textSecondary)
                    if !appState.hasGeminiAPIKey {
                        Button("Configure Gemini API key") {
                            showSettingsSheet = true
                        }
                        .buttonStyle(QuietSecondaryButtonStyle())
                        .padding(.top, Theme.Space.xs)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func messageView(_ message: AgentMessage) -> some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: Theme.Space.xxl)
                Text(message.text)
                    .font(Theme.Fonts.body)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .padding(.horizontal, Theme.Space.md)
                    .padding(.vertical, Theme.Space.sm)
                    .background(Theme.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                            .strokeBorder(Theme.Colors.hairlineStrong, lineWidth: 1)
                    )
            }
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                if !message.traces.isEmpty {
                    traceCard(steps: message.traces, isLive: false)
                }

                Text(message.text)
                    .font(Theme.Fonts.body)
                    .foregroundStyle(message.isError ? Theme.Colors.negative : Theme.Colors.textPrimary)
                    .textSelection(.enabled)

                if !message.citations.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Theme.Space.sm) {
                            ForEach(message.citations) { citation in
                                Button {
                                    Task {
                                        await appState.openFile(path: citation.filePath, jumpToLine: citation.lineNumber)
                                    }
                                } label: {
                                    KeycapBadge(
                                        text: citation.shortLabel,
                                        systemImage: "arrow.turn.down.right",
                                        tone: .accent
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func liveTracePanel(steps: [ToolTraceStep]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            if steps.isEmpty {
                SurfaceCard(padding: Theme.Space.md) {
                    HStack(spacing: Theme.Space.sm) {
                        ProgressView()
                        Text("Planning repository reads")
                            .font(Theme.Fonts.secondary)
                            .foregroundStyle(Theme.Colors.textSecondary)
                    }
                }
            } else {
                traceCard(steps: steps, isLive: true)
            }
        }
    }

    private func traceCard(steps: [ToolTraceStep], isLive: Bool) -> some View {
        SurfaceCard(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text(isLive ? "Running tools" : "Agent trace")
                        .font(Theme.Fonts.meta)
                        .foregroundStyle(Theme.Colors.textSecondary)
                    Spacer()
                    Text("\(steps.count) calls")
                        .font(Theme.Fonts.meta.monospacedDigit())
                        .foregroundStyle(Theme.Colors.textMuted)
                }
                .padding(.horizontal, Theme.Space.md)
                .padding(.vertical, Theme.Space.sm)
                .background(Theme.Colors.surfaceDeepest)

                Divider().overlay(Theme.Colors.hairline)

                ForEach(Array(steps.enumerated()), id: \.element.id) { idx, step in
                    HStack(spacing: Theme.Space.sm) {
                        StatusDot(color: traceColor(for: step.status), size: 6)
                        Text(step.toolName)
                            .font(Theme.Fonts.keycap)
                            .foregroundStyle(Theme.Colors.accentInk)
                        Text(step.argumentSummary)
                            .font(Theme.Fonts.keycap)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        if let ms = step.durationMs {
                            Text("\(ms)ms")
                                .font(Theme.Fonts.meta.monospacedDigit())
                                .foregroundStyle(Theme.Colors.textMuted)
                        } else {
                            ProgressView()
                                .scaleEffect(0.7)
                        }
                    }
                    .padding(.horizontal, Theme.Space.md)
                    .padding(.vertical, Theme.Space.sm)

                    if idx < steps.count - 1 {
                        Divider().overlay(Theme.Colors.hairline)
                    }
                }
            }
        }
    }

    private func traceColor(for status: ToolTraceStep.Status) -> Color {
        switch status {
        case .running: return Theme.Colors.accentInk
        case .completed: return Theme.Colors.positive
        case .blocked, .failed: return Theme.Colors.negative
        }
    }

    private var promptSuggestionsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.sm) {
                ForEach(starterPrompts, id: \.self) { prompt in
                    Button {
                        Task { await appState.sendAgentPrompt(prompt) }
                    } label: {
                        Text(prompt)
                            .font(Theme.Fonts.meta)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .padding(.horizontal, Theme.Space.md)
                            .padding(.vertical, Theme.Space.sm)
                            .background(Theme.Colors.surfaceCard, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                                    .strokeBorder(Theme.Colors.hairline, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Theme.Space.lg)
            .padding(.vertical, Theme.Space.sm)
        }
        .background(Theme.Colors.background)
    }

    private func composerBar(allowed: Bool) -> some View {
        HStack(spacing: Theme.Space.sm) {
            TextField("Ask Gemini about this repository", text: $promptInput, axis: .vertical)
                .font(Theme.Fonts.body)
                .lineLimit(1...4)
                .focused($isComposerFocused)
                .padding(.horizontal, Theme.Space.md)
                .padding(.vertical, Theme.Space.sm)
                .background(Theme.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .strokeBorder(Theme.Colors.hairlineStrong, lineWidth: 1)
                )
                .disabled(!allowed || appState.isAgentRunning)

            Button {
                let text = promptInput
                promptInput = ""
                isComposerFocused = false
                Task { await appState.sendAgentPrompt(text) }
            } label: {
                Image(systemName: "arrow.up")
                    .font(Theme.Fonts.bodyMedium)
                    .foregroundStyle(Theme.Colors.primaryButtonText)
                    .frame(width: 38, height: 38)
                    .background(Theme.Colors.primaryButtonFill, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Send prompt")
            .disabled(!allowed || appState.isAgentRunning || promptInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity((!allowed || appState.isAgentRunning || promptInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? 0.45 : 1.0)
        }
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, Theme.Space.sm)
        .background(Theme.Colors.surfaceDeepest)
        .overlay(alignment: .top) {
            Divider().overlay(Theme.Colors.hairline)
        }
    }
}

#Preview("Agent") {
    AgentView()
        .environment(AppState())
}
