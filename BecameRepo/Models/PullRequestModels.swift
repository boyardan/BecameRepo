import Foundation

enum PRRoleFilter: String, CaseIterable, Identifiable {
    case reviewer = "REVIEWER"
    case author = "AUTHOR"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .reviewer: return "To review"
        case .author: return "Created by me"
        }
    }
}

enum PRReviewStatus: String, Hashable {
    case approved = "APPROVED"
    case needsWork = "NEEDS_WORK"
    case unapproved = "UNAPPROVED"

    var label: String {
        switch self {
        case .approved: return "Approved"
        case .needsWork: return "Needs work"
        case .unapproved: return "Pending"
        }
    }
}

struct PRParticipant: Identifiable, Hashable {
    var id: String { slug }
    let slug: String
    let displayName: String
    let status: PRReviewStatus
}

struct PullRequestItem: Identifiable, Hashable {
    let id: String
    let prNumber: Int
    let title: String
    let description: String
    let state: String
    let authorName: String
    let projectKey: String
    let repoSlug: String
    let repoName: String
    let sourceBranch: String
    let targetBranch: String
    let updatedLabel: String
    let commentCount: Int
    let reviewers: [PRParticipant]
    let connectionID: UUID?
    let sourceLabel: String
    let isDemo: Bool

    var approvedCount: Int {
        reviewers.filter { $0.status == .approved }.count
    }

    var needsWorkCount: Int {
        reviewers.filter { $0.status == .needsWork }.count
    }
}

struct PRFileChange: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let changeType: String

    var shortBadge: String {
        switch changeType.uppercased() {
        case "ADD", "ADDED": return "A"
        case "DELETE", "REMOVED": return "D"
        case "MOVE", "RENAMED": return "R"
        default: return "M"
        }
    }
}

struct PRDiffLine: Identifiable, Hashable {
    enum Kind: Hashable {
        case hunk
        case context
        case added
        case removed
    }

    let id: Int
    let kind: Kind
    let oldLine: Int?
    let newLine: Int?
    let text: String
}

struct PRCommentEntry: Identifiable, Hashable {
    let id: String
    let authorName: String
    let text: String
    let dateLabel: String
    let filePath: String?
    let lineNumber: Int?
}
