import Foundation
import SwiftUI

enum MainTab: Hashable {
    case repos
    case files
    case code
    case agent
}

enum AppearancePreference: String, CaseIterable, Identifiable {
    case dark
    case light
    case system

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        case .system: return "System"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

@MainActor
@Observable
final class AppState {
    private static let connectionsDefaultsKey = "becameRepo.connections.v1"
    private static let lockedRepoDefaultsKey = "becameRepo.aiLockedRepos.v1"
    private static let bookmarksDefaultsKey = "becameRepo.bookmarks.v1"
    private static let modelDefaultsKey = "becameRepo.geminiModel.v1"
    private static let appearanceDefaultsKey = "becameRepo.appearance.v1"
    static let geminiKeychainAccount = "gemini.api.key"

    let liveService = LiveBitbucketService()
    let demoService = DemoBitbucketService.shared
    let agentService = GeminiAgentService()

    var selectedTab: MainTab = .repos
    var connections: [BitbucketConnection] = []
    var repositories: [Repository] = []
    var reposState: LoadState<[Repository]> = .idle

    var activeRepo: Repository?
    var activeDirectoryPath: String = ""
    var activeFilePath: String?
    var activeFileContent: String = ""
    var fileLoadState: LoadState<String> = .idle
    var highlightedRange: ClosedRange<Int>?
    var pendingJumpLine: Int?

    var aiLockedRepoIDs: Set<String> = ["demo:vault-signing-bridge"]
    var bookmarks: [CodeBookmark] = []

    var selectedModel: GeminiModelOption = .flash25 {
        didSet { UserDefaults.standard.set(selectedModel.rawValue, forKey: Self.modelDefaultsKey) }
    }

    var appearance: AppearancePreference = .dark {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: Self.appearanceDefaultsKey) }
    }

    var agentMessages: [AgentMessage] = []
    var activeTraces: [ToolTraceStep] = []
    var isAgentRunning: Bool = false
    var pendingSelectionContext: CodeSelectionContext?

    init() {
        loadPersistedSettings()
        repositories = demoService.repositories
        reposState = .loaded(repositories)
        if let first = repositories.first {
            activeRepo = first
            activeFilePath = "internal/auth/token_verifier.go"
        }
    }

    var hasGeminiAPIKey: Bool {
        guard let key = KeychainStore.load(forKey: Self.geminiKeychainAccount) else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func provider(for repo: Repository) -> BitbucketRepositoryProviding {
        repo.isDemo ? demoService : liveService
    }

    func connection(for repo: Repository) -> BitbucketConnection? {
        guard let id = repo.connectionID else { return nil }
        return connections.first(where: { $0.id == id })
    }

    func isAIAllowed(for repo: Repository) -> Bool {
        !aiLockedRepoIDs.contains(repo.id)
    }

    func toggleAIAllowed(for repo: Repository) {
        if aiLockedRepoIDs.contains(repo.id) {
            aiLockedRepoIDs.remove(repo.id)
        } else {
            aiLockedRepoIDs.insert(repo.id)
        }
        UserDefaults.standard.set(Array(aiLockedRepoIDs), forKey: Self.lockedRepoDefaultsKey)
    }

    func saveConnection(_ connection: BitbucketConnection, token: String) async {
        _ = KeychainStore.save(token, forKey: connection.keychainKey)
        if let idx = connections.firstIndex(where: { $0.id == connection.id }) {
            connections[idx] = connection
        } else {
            connections.append(connection)
        }
        persistConnections()
        await refreshRepositories()
    }

    func removeConnection(_ connection: BitbucketConnection) async {
        KeychainStore.delete(forKey: connection.keychainKey)
        connections.removeAll(where: { $0.id == connection.id })
        persistConnections()
        await refreshRepositories()
    }

    func refreshRepositories() async {
        reposState = .loading
        var combined: [Repository] = []
        var firstError: String?

        for conn in connections {
            do {
                let remoteRepos = try await liveService.listRepositories(for: conn)
                combined.append(contentsOf: remoteRepos)
            } catch {
                if firstError == nil {
                    firstError = error.localizedDescription
                }
            }
        }

        if combined.isEmpty && !connections.isEmpty, let firstError {
            repositories = demoService.repositories
            reposState = .failed(firstError)
            return
        }

        combined.append(contentsOf: demoService.repositories)
        repositories = combined
        reposState = .loaded(combined)

        if activeRepo == nil, let first = combined.first {
            activeRepo = first
        }
    }

    func openRepository(_ repo: Repository) {
        activeRepo = repo
        activeDirectoryPath = ""
        highlightedRange = nil
        pendingJumpLine = nil
        selectedTab = .files
    }

    func switchBranch(_ branch: String) {
        guard var repo = activeRepo else { return }
        repo.activeBranch = branch
        activeRepo = repo
        if let idx = repositories.firstIndex(where: { $0.id == repo.id }) {
            repositories[idx].activeBranch = branch
        }
        activeDirectoryPath = ""
        if let path = activeFilePath {
            Task { await openFile(path: path, jumpToLine: nil) }
        }
    }

    func openFile(path: String, jumpToLine: Int? = nil) async {
        guard let repo = activeRepo else { return }
        activeFilePath = path
        pendingJumpLine = jumpToLine
        if let jumpToLine {
            highlightedRange = jumpToLine...jumpToLine
        } else {
            highlightedRange = nil
        }
        selectedTab = .code
        fileLoadState = .loading

        do {
            let content = try await provider(for: repo).readFile(
                repo: repo,
                branch: repo.activeBranch,
                path: path,
                connection: connection(for: repo)
            )
            activeFileContent = content
            fileLoadState = .loaded(content)
        } catch {
            activeFileContent = ""
            fileLoadState = .failed(error.localizedDescription)
        }
    }

    func askGeminiAboutSelection(startLine: Int, endLine: Int) {
        guard let repo = activeRepo, let filePath = activeFilePath else { return }
        let lines = activeFileContent.components(separatedBy: .newlines)
        let clampedStart = max(1, min(startLine, lines.count))
        let clampedEnd = max(clampedStart, min(endLine, lines.count))
        let excerpt = (clampedStart...clampedEnd).map { idx in
            "\(idx): \(lines[idx - 1])"
        }.joined(separator: "\n")

        let context = CodeSelectionContext(
            repoID: repo.id,
            repoName: repo.name,
            branch: repo.activeBranch,
            filePath: filePath,
            startLine: clampedStart,
            endLine: clampedEnd,
            excerpt: excerpt
        )
        pendingSelectionContext = context
        selectedTab = .agent
        Task {
            await sendAgentPrompt("Explain \(context.referenceLabel) and highlight any edge cases.")
        }
    }

    func sendAgentPrompt(_ rawPrompt: String) async {
        let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let repo = activeRepo else { return }
        guard isAIAllowed(for: repo) else { return }

        let selection = pendingSelectionContext
        pendingSelectionContext = nil

        agentMessages.append(AgentMessage(role: .user, text: trimmed, traces: [], citations: []))
        isAgentRunning = true
        activeTraces = []

        do {
            let reply = try await agentService.runTurn(
                prompt: trimmed,
                history: agentMessages.dropLast(),
                repo: repo,
                branch: repo.activeBranch,
                openFilePath: activeFilePath,
                selection: selection,
                model: selectedModel,
                apiKey: KeychainStore.load(forKey: Self.geminiKeychainAccount),
                provider: provider(for: repo),
                connection: connection(for: repo),
                onTraceUpdate: { [weak self] steps in
                    self?.activeTraces = steps
                }
            )
            agentMessages.append(reply)
        } catch {
            agentMessages.append(AgentMessage(
                role: .assistant,
                text: error.localizedDescription,
                traces: activeTraces,
                citations: [],
                isError: true
            ))
        }

        activeTraces = []
        isAgentRunning = false
    }

    func toggleBookmark(line: Int) {
        guard let repo = activeRepo, let filePath = activeFilePath else { return }
        if let idx = bookmarks.firstIndex(where: { $0.repoID == repo.id && $0.filePath == filePath && $0.lineNumber == line }) {
            bookmarks.remove(at: idx)
        } else {
            bookmarks.insert(CodeBookmark(
                id: UUID(),
                repoID: repo.id,
                repoName: repo.name,
                branch: repo.activeBranch,
                filePath: filePath,
                lineNumber: line
            ), at: 0)
        }
        persistBookmarks()
    }

    func isBookmarked(filePath: String, line: Int) -> Bool {
        guard let repo = activeRepo else { return false }
        return bookmarks.contains(where: { $0.repoID == repo.id && $0.filePath == filePath && $0.lineNumber == line })
    }

    private func loadPersistedSettings() {
        if let data = UserDefaults.standard.data(forKey: Self.connectionsDefaultsKey),
           let decoded = try? JSONDecoder().decode([BitbucketConnection].self, from: data) {
            connections = decoded
        }
        if let locked = UserDefaults.standard.stringArray(forKey: Self.lockedRepoDefaultsKey) {
            aiLockedRepoIDs = Set(locked)
        }
        if let data = UserDefaults.standard.data(forKey: Self.bookmarksDefaultsKey),
           let decoded = try? JSONDecoder().decode([CodeBookmark].self, from: data) {
            bookmarks = decoded
        }
        if let rawModel = UserDefaults.standard.string(forKey: Self.modelDefaultsKey),
           let model = GeminiModelOption(rawValue: rawModel) {
            selectedModel = model
        }
        if let rawAppearance = UserDefaults.standard.string(forKey: Self.appearanceDefaultsKey),
           let pref = AppearancePreference(rawValue: rawAppearance) {
            appearance = pref
        }
    }

    private func persistConnections() {
        if let data = try? JSONEncoder().encode(connections) {
            UserDefaults.standard.set(data, forKey: Self.connectionsDefaultsKey)
        }
    }

    private func persistBookmarks() {
        if let data = try? JSONEncoder().encode(bookmarks) {
            UserDefaults.standard.set(data, forKey: Self.bookmarksDefaultsKey)
        }
    }
}
