import Foundation

enum BitbucketHostType: String, Codable, CaseIterable, Identifiable {
    case server = "server"
    case cloud = "cloud"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .server: return "Server / Data Center"
        case .cloud: return "Bitbucket Cloud"
        }
    }
}

struct BitbucketConnection: Identifiable, Codable, Hashable {
    let id: UUID
    var displayName: String
    var hostType: BitbucketHostType
    var baseURL: String
    var workspaceOrProject: String
    var username: String

    var keychainKey: String {
        "bitbucket.token.\(id.uuidString)"
    }

    var normalizedBaseURL: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("/") {
            return String(trimmed.dropLast())
        }
        return trimmed
    }
}

struct Repository: Identifiable, Hashable, Codable {
    let id: String
    let slug: String
    let name: String
    let projectKey: String
    let description: String
    let defaultBranch: String
    var activeBranch: String
    let language: String
    let updatedLabel: String
    let commitCount: Int
    let connectionID: UUID?
    let sourceLabel: String
    let isDemo: Bool
}

struct RepoFileNode: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let isDirectory: Bool
    let lineCount: Int?

    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }
}

struct CommitEntry: Identifiable, Hashable {
    let id: String
    let shortHash: String
    let message: String
    let author: String
    let dateLabel: String
}

struct CodeSearchMatch: Identifiable, Hashable {
    var id: String { "\(path):\(lineNumber):\(snippet.prefix(24))" }
    let path: String
    let lineNumber: Int
    let snippet: String
}

struct CodeBookmark: Identifiable, Codable, Hashable {
    let id: UUID
    let repoID: String
    let repoName: String
    let branch: String
    let filePath: String
    let lineNumber: Int
}

enum LoadState<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(String)
}
