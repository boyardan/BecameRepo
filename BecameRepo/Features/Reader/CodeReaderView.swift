import SwiftUI

struct CodeReaderView: View {
    @Environment(AppState.self) private var appState
    @State private var wrapLines = false
    @State private var anchorLine: Int?
    @State private var selectedEndLine: Int?

    private var activeFilename: String {
        guard let path = appState.activeFilePath else { return "Code" }
        return (path as NSString).lastPathComponent
    }

    private var activeExtension: String {
        guard let path = appState.activeFilePath else { return "" }
        return (path as NSString).pathExtension.lowercased()
    }

    private var activeRange: ClosedRange<Int>? {
        if let a = anchorLine, let b = selectedEndLine {
            return min(a, b)...max(a, b)
        }
        return appState.highlightedRange
    }

    var body: some View {
        NavigationStack {
            Group {
                if let repo = appState.activeRepo, let filePath = appState.activeFilePath {
                    fileBody(repo: repo, filePath: filePath)
                } else {
                    StateFeedbackView(
                        systemImage: "chevron.left.forwardslash.chevron.right",
                        title: "No file open",
                        message: "Open a file from the Files tab or tap a citation in the Agent tab."
                    )
                }
            }
            .background(Theme.Colors.background)
            .navigationTitle(activeFilename)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        withAnimation(Theme.Motion.fast) {
                            wrapLines.toggle()
                        }
                    } label: {
                        Image(systemName: wrapLines ? "text.alignleft" : "arrow.right.to.line")
                    }
                    .accessibilityLabel(wrapLines ? "Disable line wrap" : "Enable line wrap")

                    if let filePath = appState.activeFilePath {
                        let line = activeRange?.lowerBound ?? 1
                        let saved = appState.isBookmarked(filePath: filePath, line: line)
                        Button {
                            appState.toggleBookmark(line: line)
                        } label: {
                            Image(systemName: saved ? "bookmark.fill" : "bookmark")
                        }
                        .accessibilityLabel(saved ? "Remove bookmark" : "Bookmark line")
                    }
                }
            }
            .onChange(of: appState.activeFilePath) { _, _ in
                anchorLine = nil
                selectedEndLine = nil
            }
            .task(id: "\(appState.activeRepo?.id ?? ""):\(appState.activeFilePath ?? "")") {
                if let path = appState.activeFilePath, case .idle = appState.fileLoadState {
                    await appState.openFile(path: path, jumpToLine: appState.pendingJumpLine)
                }
            }
        }
    }

    @ViewBuilder
    private func fileBody(repo: Repository, filePath: String) -> some View {
        switch appState.fileLoadState {
        case .idle, .loading:
            StateFeedbackView(
                systemImage: "doc.text",
                title: "Loading file",
                message: filePath
            )

        case let .failed(error):
            StateFeedbackView(
                systemImage: "exclamationmark.triangle",
                title: "Could not read file",
                message: error,
                actionTitle: "Retry"
            ) {
                Task { await appState.openFile(path: filePath, jumpToLine: appState.pendingJumpLine) }
            }

        case let .loaded(content):
            codeCanvas(repo: repo, filePath: filePath, content: content)
        }
    }

    private func codeCanvas(repo: Repository, filePath: String, content: String) -> some View {
        let rawLines = content.components(separatedBy: .newlines)
        let lines = rawLines.map { $0.replacingOccurrences(of: "\t", with: "    ") }
        let maxChars = lines.reduce(0) { max($0, $1.count) }
        let horizontalWidth = max(360, CGFloat(maxChars) * 8.4 + 84)

        return VStack(spacing: 0) {
            HStack(spacing: Theme.Space.sm) {
                KeycapBadge(text: filePath, tone: .neutral)
                Spacer()
                Text("\(lines.count) lines")
                    .font(Theme.Fonts.meta.monospacedDigit())
                    .foregroundStyle(Theme.Colors.textMuted)
            }
            .padding(.horizontal, Theme.Space.lg)
            .padding(.vertical, Theme.Space.sm)
            .background(Theme.Colors.surfaceDeepest)
            .overlay(alignment: .bottom) {
                Divider().overlay(Theme.Colors.hairline)
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    if wrapLines {
                        codeLinesStack(lines: lines, fixedWidth: nil)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    } else {
                        ScrollView(.horizontal, showsIndicators: true) {
                            codeLinesStack(lines: lines, fixedWidth: horizontalWidth)
                                .frame(width: horizontalWidth, alignment: .topLeading)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .onChange(of: appState.pendingJumpLine) { _, targetLine in
                    guard let targetLine else { return }
                    withAnimation(Theme.Motion.panel) {
                        proxy.scrollTo(targetLine, anchor: .center)
                    }
                    anchorLine = targetLine
                    selectedEndLine = targetLine
                    appState.pendingJumpLine = nil
                }
                .onAppear {
                    if let targetLine = appState.pendingJumpLine {
                        proxy.scrollTo(targetLine, anchor: .center)
                        anchorLine = targetLine
                        selectedEndLine = targetLine
                        appState.pendingJumpLine = nil
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let range = activeRange {
                selectionActionBar(repo: repo, range: range)
            }
        }
    }

    private func codeLinesStack(lines: [String], fixedWidth: CGFloat?) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { idx, lineText in
                let lineNumber = idx + 1
                let isSelected = activeRange?.contains(lineNumber) ?? false

                codeLineRow(lineNumber: lineNumber, text: lineText, isSelected: isSelected, fixedWidth: fixedWidth)
                    .id(lineNumber)
                    .onTapGesture {
                        handleLineTap(lineNumber)
                    }
            }
        }
        .padding(.vertical, Theme.Space.sm)
        .padding(.bottom, Theme.Space.xxl)
    }

    private func codeLineRow(lineNumber: Int, text: String, isSelected: Bool, fixedWidth: CGFloat?) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.md) {
            Text("\(lineNumber)")
                .font(Theme.Fonts.lineNumber)
                .foregroundStyle(isSelected ? Theme.Colors.accentInk : Theme.Colors.textMuted)
                .frame(width: 38, alignment: .trailing)
                .padding(.top, 2)

            if wrapLines {
                Text(SyntaxHighlighter.highlightLine(text.isEmpty ? " " : text, fileExtension: activeExtension))
                    .font(Theme.Fonts.code)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(SyntaxHighlighter.highlightLine(text.isEmpty ? " " : text, fileExtension: activeExtension))
                    .font(Theme.Fonts.code)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.leading, Theme.Space.sm)
        .padding(.trailing, Theme.Space.lg)
        .padding(.vertical, 3)
        .frame(width: fixedWidth, alignment: .leading)
        .frame(maxWidth: fixedWidth == nil ? .infinity : nil, alignment: .leading)
        .background(isSelected ? Theme.Colors.accentSoft : Color.clear)
        .overlay(alignment: .leading) {
            if isSelected {
                Rectangle()
                    .fill(Theme.Colors.accent)
                    .frame(width: 2)
            }
        }
        .contentShape(Rectangle())
    }

    private func selectionActionBar(repo: Repository, range: ClosedRange<Int>) -> some View {
        let label = range.lowerBound == range.upperBound
            ? "Line \(range.lowerBound)"
            : "Lines \(range.lowerBound)–\(range.upperBound)"
        let aiAllowed = appState.isAIAllowed(for: repo)

        return HStack(spacing: Theme.Space.sm) {
            KeycapBadge(text: label, tone: .accent)

            Spacer()

            Button("Clear") {
                withAnimation(Theme.Motion.fast) {
                    anchorLine = nil
                    selectedEndLine = nil
                    appState.highlightedRange = nil
                }
            }
            .buttonStyle(QuietSecondaryButtonStyle())

            Button {
                appState.askGeminiAboutSelection(startLine: range.lowerBound, endLine: range.upperBound)
            } label: {
                Text(aiAllowed ? "Ask Gemini" : "AI locked")
            }
            .buttonStyle(QuietPrimaryButtonStyle(isAccent: true))
            .frame(maxWidth: 144)
            .disabled(!aiAllowed)
            .opacity(aiAllowed ? 1.0 : 0.45)
        }
        .padding(Theme.Space.md)
        .background(Theme.Colors.surfaceCard)
        .overlay(alignment: .top) {
            Divider().overlay(Theme.Colors.hairlineStrong)
        }
    }

    private func handleLineTap(_ lineNumber: Int) {
        withAnimation(Theme.Motion.fast) {
            if anchorLine == nil {
                anchorLine = lineNumber
                selectedEndLine = lineNumber
            } else if anchorLine == lineNumber && selectedEndLine == lineNumber {
                anchorLine = nil
                selectedEndLine = nil
                appState.highlightedRange = nil
                return
            } else if let anchor = anchorLine {
                selectedEndLine = lineNumber
                anchorLine = min(anchor, lineNumber)
                selectedEndLine = max(anchor, lineNumber)
            }
            if let a = anchorLine, let b = selectedEndLine {
                appState.highlightedRange = min(a, b)...max(a, b)
            }
        }
    }
}

#Preview("Code Canvas") {
    CodeReaderView()
        .environment(AppState())
}
