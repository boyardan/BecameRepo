import Foundation

enum GeminiModelCatalog {
    static let defaultModelID = "gemini-3.5-flash-lite"

    static let fallbackModelIDs = [
        "gemini-3.5-flash-lite",
        "gemini-3.5-flash",
        "gemini-3.5-pro"
    ]

    static func label(for modelID: String) -> String {
        modelID
            .replacingOccurrences(of: "gemini-", with: "Gemini ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { word in
                let text = String(word)
                return text.first?.isNumber == true ? text : text.prefix(1).uppercased() + text.dropFirst()
            }
            .joined(separator: " ")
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
