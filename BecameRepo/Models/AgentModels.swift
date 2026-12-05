import Foundation

enum GeminiModelOption: String, CaseIterable, Identifiable, Codable {
    case flash25 = "gemini-2.5-flash"
    case pro25 = "gemini-2.5-pro"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .flash25: return "Gemini 2.5 Flash"
        case .pro25: return "Gemini 2.5 Pro"
        }
    }

    var summary: String {
        switch self {
        case .flash25: return "Fast multi-file code reading and tool calls"
        case .pro25: return "Deeper architectural tracing for complex modules"
        }
    }
}

struct ToolTraceStep: Identifiable, Hashable {
    enum Status: Hashable {
        case running
        case completed
        case blocked
        case failed
    }

    let id = UUID()
    let toolName: String
    let argumentSummary: String
    var durationMs: Int?
    var status: Status
}

struct CodeCitation: Identifiable, Hashable {
    var id: String { "\(filePath):\(lineNumber)" }
    let filePath: String
    let lineNumber: Int

    var shortLabel: String {
        let filename = (filePath as NSString).lastPathComponent
        return "\(filename):\(lineNumber)"
    }
}

struct AgentMessage: Identifiable, Hashable {
    enum Role: Hashable {
        case user
        case assistant
    }

    let id = UUID()
    let role: Role
    var text: String
    var traces: [ToolTraceStep]
    var citations: [CodeCitation]
    var isError: Bool = false
}

struct CodeSelectionContext: Hashable {
    let repoID: String
    let repoName: String
    let branch: String
    let filePath: String
    let startLine: Int
    let endLine: Int
    let excerpt: String

    var referenceLabel: String {
        let name = (filePath as NSString).lastPathComponent
        if startLine == endLine {
            return "\(name):\(startLine)"
        }
        return "\(name):\(startLine)-\(endLine)"
    }
}
