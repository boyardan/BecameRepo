import Foundation

protocol BitbucketPullRequestProviding {
    func listDashboardPullRequests(role: PRRoleFilter, connection: BitbucketConnection) async throws -> [PullRequestItem]
    func listPullRequestChanges(pr: PullRequestItem, connection: BitbucketConnection?) async throws -> [PRFileChange]
    func fetchPullRequestDiff(pr: PullRequestItem, filePath: String, connection: BitbucketConnection?) async throws -> [PRDiffLine]
    func listPullRequestComments(pr: PullRequestItem, connection: BitbucketConnection?) async throws -> [PRCommentEntry]
    func postPullRequestComment(pr: PullRequestItem, text: String, connection: BitbucketConnection?) async throws
    func updatePullRequestApproval(pr: PullRequestItem, status: PRReviewStatus, connection: BitbucketConnection?) async throws
}

extension LiveBitbucketService: BitbucketPullRequestProviding {
    func listDashboardPullRequests(role: PRRoleFilter, connection: BitbucketConnection) async throws -> [PullRequestItem] {
        let token = try requireToken(for: connection)

        switch connection.hostType {
        case .server:
            let endpoint = "/rest/api/1.0/dashboard/pull-requests?state=OPEN&role=\(role.rawValue)&limit=50"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
            let decoded = try JSONDecoder().decode(ServerPRPage.self, from: data)
            return decoded.values.map { item in
                let reviewers = (item.reviewers ?? []).map { rev in
                    PRParticipant(
                        slug: rev.user.slug ?? rev.user.name,
                        displayName: rev.user.displayName ?? rev.user.name,
                        status: PRReviewStatus(rawValue: rev.status ?? "UNAPPROVED") ?? .unapproved
                    )
                }
                let updated = Date(timeIntervalSince1970: TimeInterval(item.updatedDate) / 1000.0)
                return PullRequestItem(
                    id: "\(connection.id.uuidString):\(item.toRef.repository.project.key)/\(item.toRef.repository.slug)#\(item.id)",
                    prNumber: item.id,
                    title: item.title,
                    description: item.description ?? "",
                    state: item.state,
                    authorName: item.author.user.displayName ?? item.author.user.name,
                    projectKey: item.toRef.repository.project.key,
                    repoSlug: item.toRef.repository.slug,
                    repoName: item.toRef.repository.name,
                    sourceBranch: item.fromRef.displayId,
                    targetBranch: item.toRef.displayId,
                    updatedLabel: relativeShortDate(updated),
                    commentCount: item.properties?.commentCount ?? 0,
                    reviewers: reviewers,
                    connectionID: connection.id,
                    sourceLabel: "\(item.toRef.repository.project.key) / \(connection.displayName)",
                    isDemo: false
                )
            }

        case .cloud:
            let userInfoData = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: "/2.0/user"))
            let cloudUser = try JSONDecoder().decode(CloudMeUser.self, from: userInfoData)
            let userKey = cloudUser.uuid ?? cloudUser.username ?? connection.username
            let endpoint = "/2.0/pullrequests/\(encodePath(userKey))?state=OPEN&pagelen=50"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
            let decoded = try JSONDecoder().decode(CloudPRPage.self, from: data)

            let filtered = decoded.values.filter { item in
                let isAuthor = item.author.uuid == cloudUser.uuid || item.author.username == cloudUser.username
                return role == .author ? isAuthor : !isAuthor
            }

            return filtered.map { item in
                let repoName = item.destination.repository.name
                let repoSlug = item.destination.repository.full_name?.split(separator: "/").last.map(String.init) ?? repoName
                let workspace = item.destination.repository.full_name?.split(separator: "/").first.map(String.init) ?? connection.workspaceOrProject
                return PullRequestItem(
                    id: "\(connection.id.uuidString):\(workspace)/\(repoSlug)#\(item.id)",
                    prNumber: item.id,
                    title: item.title,
                    description: item.description ?? "",
                    state: item.state,
                    authorName: item.author.display_name,
                    projectKey: workspace,
                    repoSlug: repoSlug,
                    repoName: repoName,
                    sourceBranch: item.source.branch.name,
                    targetBranch: item.destination.branch.name,
                    updatedLabel: formatISODate(item.updated_on),
                    commentCount: item.comment_count ?? 0,
                    reviewers: [],
                    connectionID: connection.id,
                    sourceLabel: "\(workspace) / Cloud",
                    isDemo: false
                )
            }
        }
    }

    func listPullRequestChanges(pr: PullRequestItem, connection: BitbucketConnection?) async throws -> [PRFileChange] {
        guard let connection else { return [] }
        let token = try requireToken(for: connection)

        switch connection.hostType {
        case .server:
            let endpoint = "/rest/api/1.0/projects/\(encodePath(pr.projectKey))/repos/\(encodePath(pr.repoSlug))/pull-requests/\(pr.prNumber)/changes?limit=200"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
            let decoded = try JSONDecoder().decode(ServerPRChangesPage.self, from: data)
            return decoded.values.map { change in
                PRFileChange(path: change.path.toString, changeType: change.type)
            }

        case .cloud:
            let endpoint = "/2.0/repositories/\(encodePath(pr.projectKey))/\(encodePath(pr.repoSlug))/pullrequests/\(pr.prNumber)/diffstat?pagelen=100"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
            let decoded = try JSONDecoder().decode(CloudDiffstatPage.self, from: data)
            return decoded.values.compactMap { item in
                guard let path = item.new?.path ?? item.old?.path else { return nil }
                return PRFileChange(path: path, changeType: item.status.uppercased())
            }
        }
    }

    func fetchPullRequestDiff(pr: PullRequestItem, filePath: String, connection: BitbucketConnection?) async throws -> [PRDiffLine] {
        guard let connection else { return [] }
        let token = try requireToken(for: connection)

        switch connection.hostType {
        case .server:
            let encodedFile = filePath.split(separator: "/").map { encodePath(String($0)) }.joined(separator: "/")
            let endpoint = "/rest/api/1.0/projects/\(encodePath(pr.projectKey))/repos/\(encodePath(pr.repoSlug))/pull-requests/\(pr.prNumber)/diff/\(encodedFile)?contextLines=3"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
            let decoded = try JSONDecoder().decode(ServerDiffResponse.self, from: data)

            var lines: [PRDiffLine] = []
            var nextID = 0
            for diff in decoded.diffs {
                for hunk in diff.hunks ?? [] {
                    let header = "@@ -\(hunk.sourceLine),\(hunk.sourceSpan) +\(hunk.destinationLine),\(hunk.destinationSpan) @@"
                    lines.append(PRDiffLine(id: nextID, kind: .hunk, oldLine: nil, newLine: nil, text: header))
                    nextID += 1

                    for segment in hunk.segments ?? [] {
                        let kind: PRDiffLine.Kind
                        switch segment.type.uppercased() {
                        case "ADDED": kind = .added
                        case "REMOVED": kind = .removed
                        default: kind = .context
                        }
                        for line in segment.lines ?? [] {
                            lines.append(PRDiffLine(
                                id: nextID,
                                kind: kind,
                                oldLine: kind == .added ? nil : line.source,
                                newLine: kind == .removed ? nil : line.destination,
                                text: line.line
                            ))
                            nextID += 1
                        }
                    }
                }
            }
            return lines

        case .cloud:
            let endpoint = "/2.0/repositories/\(encodePath(pr.projectKey))/\(encodePath(pr.repoSlug))/pullrequests/\(pr.prNumber)/diff?path=\(encodeQuery(filePath))"
            var request = try buildRequest(connection: connection, token: token, pathAndQuery: endpoint)
            request.setValue("text/plain", forHTTPHeaderField: "Accept")
            let data = try await execute(request)
            let raw = String(data: data, encoding: .utf8) ?? ""
            return parseUnifiedDiff(raw)
        }
    }

    func listPullRequestComments(pr: PullRequestItem, connection: BitbucketConnection?) async throws -> [PRCommentEntry] {
        guard let connection else { return [] }
        let token = try requireToken(for: connection)

        switch connection.hostType {
        case .server:
            let endpoint = "/rest/api/1.0/projects/\(encodePath(pr.projectKey))/repos/\(encodePath(pr.repoSlug))/pull-requests/\(pr.prNumber)/activities?limit=100"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
            let decoded = try JSONDecoder().decode(ServerPRActivitiesPage.self, from: data)

            var entries: [PRCommentEntry] = []
            func appendComment(_ comment: ServerPRComment, anchor: ServerCommentAnchor?) {
                let created = Date(timeIntervalSince1970: TimeInterval(comment.createdDate) / 1000.0)
                entries.append(PRCommentEntry(
                    id: "\(comment.id)",
                    authorName: comment.author.displayName ?? comment.author.name,
                    text: comment.text,
                    dateLabel: relativeShortDate(created),
                    filePath: anchor?.path,
                    lineNumber: anchor?.line
                ))
                for reply in comment.comments ?? [] {
                    appendComment(reply, anchor: anchor)
                }
            }

            for act in decoded.values where act.action == "COMMENTED" {
                if let comment = act.comment {
                    appendComment(comment, anchor: act.commentAnchor)
                }
            }
            return entries

        case .cloud:
            let endpoint = "/2.0/repositories/\(encodePath(pr.projectKey))/\(encodePath(pr.repoSlug))/pullrequests/\(pr.prNumber)/comments?pagelen=100"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
            let decoded = try JSONDecoder().decode(CloudPRCommentsPage.self, from: data)
            return decoded.values.map { c in
                PRCommentEntry(
                    id: "\(c.id)",
                    authorName: c.user.display_name,
                    text: c.content.raw,
                    dateLabel: formatISODate(c.created_on),
                    filePath: c.inline?.path,
                    lineNumber: c.inline?.to ?? c.inline?.from
                )
            }
        }
    }

    func postPullRequestComment(pr: PullRequestItem, text: String, connection: BitbucketConnection?) async throws {
        guard let connection else { throw BitbucketError.missingCredentials }
        let token = try requireToken(for: connection)

        switch connection.hostType {
        case .server:
            let endpoint = "/rest/api/1.0/projects/\(encodePath(pr.projectKey))/repos/\(encodePath(pr.repoSlug))/pull-requests/\(pr.prNumber)/comments"
            var request = try buildRequest(connection: connection, token: token, pathAndQuery: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text])
            _ = try await execute(request)

        case .cloud:
            let endpoint = "/2.0/repositories/\(encodePath(pr.projectKey))/\(encodePath(pr.repoSlug))/pullrequests/\(pr.prNumber)/comments"
            var request = try buildRequest(connection: connection, token: token, pathAndQuery: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["content": ["raw": text]])
            _ = try await execute(request)
        }
    }

    func updatePullRequestApproval(pr: PullRequestItem, status: PRReviewStatus, connection: BitbucketConnection?) async throws {
        guard let connection else { throw BitbucketError.missingCredentials }
        let token = try requireToken(for: connection)

        switch connection.hostType {
        case .server:
            var whoamiReq = try buildRequest(connection: connection, token: token, pathAndQuery: "/plugins/servlet/applinks/whoami")
            whoamiReq.setValue("text/plain", forHTTPHeaderField: "Accept")
            let whoamiData = try await execute(whoamiReq)
            let userSlug = String(data: whoamiData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !userSlug.isEmpty else {
                throw BitbucketError.unauthorized
            }

            let endpoint = "/rest/api/1.0/projects/\(encodePath(pr.projectKey))/repos/\(encodePath(pr.repoSlug))/pull-requests/\(pr.prNumber)/participants/\(encodePath(userSlug))"
            var request = try buildRequest(connection: connection, token: token, pathAndQuery: endpoint)
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["status": status.rawValue])
            _ = try await execute(request)

        case .cloud:
            let base = "/2.0/repositories/\(encodePath(pr.projectKey))/\(encodePath(pr.repoSlug))/pullrequests/\(pr.prNumber)"
            let endpoint: String
            let method: String
            switch status {
            case .approved:
                endpoint = "\(base)/approve"
                method = "POST"
            case .needsWork:
                endpoint = "\(base)/request-changes"
                method = "POST"
            case .unapproved:
                endpoint = "\(base)/approve"
                method = "DELETE"
            }
            var request = try buildRequest(connection: connection, token: token, pathAndQuery: endpoint)
            request.httpMethod = method
            _ = try await execute(request)
        }
    }

    private func relativeShortDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func parseUnifiedDiff(_ raw: String) -> [PRDiffLine] {
        var result: [PRDiffLine] = []
        var oldNo = 0
        var newNo = 0
        var idx = 0

        for line in raw.components(separatedBy: .newlines) {
            if line.hasPrefix("diff --git") || line.hasPrefix("index ") || line.hasPrefix("--- ") || line.hasPrefix("+++ ") {
                continue
            }
            if line.hasPrefix("@@") {
                result.append(PRDiffLine(id: idx, kind: .hunk, oldLine: nil, newLine: nil, text: line))
                idx += 1
                continue
            }
            if line.hasPrefix("+") {
                newNo += 1
                result.append(PRDiffLine(id: idx, kind: .added, oldLine: nil, newLine: newNo, text: String(line.dropFirst())))
            } else if line.hasPrefix("-") {
                oldNo += 1
                result.append(PRDiffLine(id: idx, kind: .removed, oldLine: oldNo, newLine: nil, text: String(line.dropFirst())))
            } else {
                oldNo += 1
                newNo += 1
                let clean = line.hasPrefix(" ") ? String(line.dropFirst()) : line
                result.append(PRDiffLine(id: idx, kind: .context, oldLine: oldNo, newLine: newNo, text: clean))
            }
            idx += 1
        }
        return result
    }
}

extension DemoBitbucketService: BitbucketPullRequestProviding {
    func listDashboardPullRequests(role: PRRoleFilter, connection: BitbucketConnection) async throws -> [PullRequestItem] {
        demoPullRequests(for: role)
    }

    func demoPullRequests(for role: PRRoleFilter) -> [PullRequestItem] {
        let all: [PullRequestItem] = [
            PullRequestItem(
                id: "demo:PAY/settlement-core#412",
                prNumber: 412,
                title: "Enforce clock skew window on bearer JWT verifier",
                description: "Tightens bearer header parsing and rejects expired tokens before batch settlement dispatch.",
                state: "OPEN",
                authorName: "Raka Pratama",
                projectKey: "PAY",
                repoSlug: "settlement-core",
                repoName: "settlement-core",
                sourceBranch: "feat/idempotency-guard",
                targetBranch: "release/2.14",
                updatedLabel: "22m ago",
                commentCount: 2,
                reviewers: [
                    PRParticipant(slug: "nadia", displayName: "Nadia Kusuma", status: .approved),
                    PRParticipant(slug: "boyardan", displayName: "You", status: .unapproved)
                ],
                connectionID: nil,
                sourceLabel: "PAY / Demo",
                isDemo: true
            ),
            PullRequestItem(
                id: "demo:WEB/merchant-portal-web#188",
                prNumber: 188,
                title: "Clear AbortController timer in fetchPayouts finally block",
                description: "Prevents lingering timeout handles when payout responses fail fast.",
                state: "OPEN",
                authorName: "You",
                projectKey: "WEB",
                repoSlug: "merchant-portal-web",
                repoName: "merchant-portal-web",
                sourceBranch: "fix/export-csv",
                targetBranch: "main",
                updatedLabel: "3h ago",
                commentCount: 1,
                reviewers: [
                    PRParticipant(slug: "dina", displayName: "Dina Wijaya", status: .needsWork)
                ],
                connectionID: nil,
                sourceLabel: "WEB / Demo",
                isDemo: true
            )
        ]
        return role == .reviewer ? [all[0]] : [all[1]]
    }

    func listPullRequestChanges(pr: PullRequestItem, connection: BitbucketConnection?) async throws -> [PRFileChange] {
        if pr.prNumber == 412 {
            return [
                PRFileChange(path: "internal/auth/token_verifier.go", changeType: "MODIFY"),
                PRFileChange(path: "internal/ledger/retry_config.go", changeType: "MODIFY")
            ]
        }
        return [PRFileChange(path: "src/api/client.ts", changeType: "MODIFY")]
    }

    func fetchPullRequestDiff(pr: PullRequestItem, filePath: String, connection: BitbucketConnection?) async throws -> [PRDiffLine] {
        [
            PRDiffLine(id: 0, kind: .hunk, oldLine: nil, newLine: nil, text: "@@ -24,6 +24,10 @@ func (v *TokenVerifier) Wrap"),
            PRDiffLine(id: 1, kind: .context, oldLine: 24, newLine: 24, text: "func (v *TokenVerifier) Wrap(next http.Handler) http.Handler {"),
            PRDiffLine(id: 2, kind: .removed, oldLine: 25, newLine: nil, text: "    raw := r.Header.Get(\"Authorization\")"),
            PRDiffLine(id: 3, kind: .added, oldLine: nil, newLine: 25, text: "    header := r.Header.Get(\"Authorization\")"),
            PRDiffLine(id: 4, kind: .added, oldLine: nil, newLine: 26, text: "    raw := strings.TrimPrefix(header, \"Bearer \")"),
            PRDiffLine(id: 5, kind: .added, oldLine: nil, newLine: 27, text: "    if raw == \"\" || raw == header {"),
            PRDiffLine(id: 6, kind: .added, oldLine: nil, newLine: 28, text: "        http.Error(w, ErrMissingBearer.Error(), http.StatusUnauthorized)"),
            PRDiffLine(id: 7, kind: .added, oldLine: nil, newLine: 29, text: "        return"),
            PRDiffLine(id: 8, kind: .added, oldLine: nil, newLine: 30, text: "    }"),
            PRDiffLine(id: 9, kind: .context, oldLine: 26, newLine: 31, text: "    next.ServeHTTP(w, r)")
        ]
    }

    func listPullRequestComments(pr: PullRequestItem, connection: BitbucketConnection?) async throws -> [PRCommentEntry] {
        [
            PRCommentEntry(
                id: "demo-c1",
                authorName: "Nadia Kusuma",
                text: "Looks clean. Please confirm whether lowercase bearer prefix should also be rejected.",
                dateLabel: "18m ago",
                filePath: "internal/auth/token_verifier.go",
                lineNumber: 26
            )
        ]
    }

    func postPullRequestComment(pr: PullRequestItem, text: String, connection: BitbucketConnection?) async throws {}
    func updatePullRequestApproval(pr: PullRequestItem, status: PRReviewStatus, connection: BitbucketConnection?) async throws {}
}

private struct ServerPRPage: Decodable {
    let values: [ServerPRItem]
}

private struct ServerPRItem: Decodable {
    let id: Int
    let title: String
    let description: String?
    let state: String
    let updatedDate: Int64
    let fromRef: ServerPRRef
    let toRef: ServerPRRef
    let author: ServerPRUserWrapper
    let reviewers: [ServerPRReviewer]?
    let properties: ServerPRProperties?
}

private struct ServerPRRef: Decodable {
    let displayId: String
    let repository: ServerPRRepo
}

private struct ServerPRRepo: Decodable {
    let slug: String
    let name: String
    let project: ServerPRProject
}

private struct ServerPRProject: Decodable {
    let key: String
}

private struct ServerPRUserWrapper: Decodable {
    let user: ServerPRUser
}

private struct ServerPRReviewer: Decodable {
    let user: ServerPRUser
    let status: String?
}

private struct ServerPRUser: Decodable {
    let name: String
    let slug: String?
    let displayName: String?
}

private struct ServerPRProperties: Decodable {
    let commentCount: Int?
}

private struct ServerPRChangesPage: Decodable {
    let values: [ServerPRChange]
}

private struct ServerPRChange: Decodable {
    let path: ServerPRPath
    let type: String
}

private struct ServerPRPath: Decodable {
    let toString: String
}

private struct ServerDiffResponse: Decodable {
    let diffs: [ServerDiffFile]
}

private struct ServerDiffFile: Decodable {
    let hunks: [ServerDiffHunk]?
}

private struct ServerDiffHunk: Decodable {
    let sourceLine: Int
    let sourceSpan: Int
    let destinationLine: Int
    let destinationSpan: Int
    let segments: [ServerDiffSegment]?
}

private struct ServerDiffSegment: Decodable {
    let type: String
    let lines: [ServerDiffLine]?
}

private struct ServerDiffLine: Decodable {
    let source: Int
    let destination: Int
    let line: String
}

private struct ServerPRActivitiesPage: Decodable {
    let values: [ServerPRActivity]
}

private struct ServerPRActivity: Decodable {
    let action: String
    let comment: ServerPRComment?
    let commentAnchor: ServerCommentAnchor?
}

private struct ServerPRComment: Decodable {
    let id: Int
    let text: String
    let createdDate: Int64
    let author: ServerPRUser
    let comments: [ServerPRComment]?
}

private struct ServerCommentAnchor: Decodable {
    let path: String?
    let line: Int?
}

private struct CloudMeUser: Decodable {
    let uuid: String?
    let username: String?
}

private struct CloudPRPage: Decodable {
    let values: [CloudPRItem]
}

private struct CloudPRItem: Decodable {
    let id: Int
    let title: String
    let description: String?
    let state: String
    let updated_on: String
    let comment_count: Int?
    let author: CloudPRAuthor
    let source: CloudPRBranchHolder
    let destination: CloudPRDestination
}

private struct CloudPRAuthor: Decodable {
    let display_name: String
    let uuid: String?
    let username: String?
}

private struct CloudPRBranchHolder: Decodable {
    let branch: CloudPRBranchName
}

private struct CloudPRDestination: Decodable {
    let branch: CloudPRBranchName
    let repository: CloudPRRepo
}

private struct CloudPRBranchName: Decodable {
    let name: String
}

private struct CloudPRRepo: Decodable {
    let name: String
    let full_name: String?
}

private struct CloudDiffstatPage: Decodable {
    let values: [CloudDiffstatItem]
}

private struct CloudDiffstatItem: Decodable {
    let status: String
    let old: CloudDiffPath?
    let new: CloudDiffPath?
}

private struct CloudDiffPath: Decodable {
    let path: String
}

private struct CloudPRCommentsPage: Decodable {
    let values: [CloudPRComment]
}

private struct CloudPRComment: Decodable {
    let id: Int
    let created_on: String
    let user: CloudPRAuthor
    let content: CloudCommentContent
    let inline: CloudInlineAnchor?
}

private struct CloudCommentContent: Decodable {
    let raw: String
}

private struct CloudInlineAnchor: Decodable {
    let path: String?
    let from: Int?
    let to: Int?
}
