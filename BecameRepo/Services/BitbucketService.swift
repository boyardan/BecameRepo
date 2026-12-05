import Foundation

enum SecretFileGuard {
    private static let blockedExtensions: Set<String> = [
        "pem", "key", "p12", "pfx", "jks", "keystore", "kdbx", "secret"
    ]

    private static let blockedNames: Set<String> = [
        ".env", "id_rsa", "id_ed25519", ".htpasswd", "credentials.json", "service-account.json"
    ]

    static func isRestricted(path: String) -> Bool {
        let lower = path.lowercased()
        let filename = (lower as NSString).lastPathComponent
        let ext = (filename as NSString).pathExtension

        if blockedNames.contains(filename) {
            return true
        }
        if filename.hasPrefix(".env.") || filename.hasPrefix("secrets.") || filename.contains("secret_key") {
            return true
        }
        if blockedExtensions.contains(ext) {
            return true
        }
        return false
    }
}

enum BitbucketError: LocalizedError {
    case invalidURL
    case missingCredentials
    case unauthorized
    case httpStatus(Int, String)
    case decodingFailed
    case fileNotFound(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Bitbucket URL is invalid."
        case .missingCredentials:
            return "Access token is missing from Keychain."
        case .unauthorized:
            return "Authentication failed. Check your Bitbucket token or permissions."
        case let .httpStatus(code, message):
            return "Bitbucket returned HTTP \(code): \(message)"
        case .decodingFailed:
            return "Unable to parse Bitbucket response."
        case let .fileNotFound(path):
            return "File not found: \(path)"
        }
    }
}

protocol BitbucketRepositoryProviding {
    func listRepositories(for connection: BitbucketConnection) async throws -> [Repository]
    func listBranches(repo: Repository, connection: BitbucketConnection?) async throws -> [String]
    func listFiles(repo: Repository, branch: String, directoryPath: String, connection: BitbucketConnection?) async throws -> [RepoFileNode]
    func listAllFilePaths(repo: Repository, branch: String, connection: BitbucketConnection?) async throws -> [String]
    func readFile(repo: Repository, branch: String, path: String, connection: BitbucketConnection?) async throws -> String
    func listCommits(repo: Repository, branch: String, limit: Int, connection: BitbucketConnection?) async throws -> [CommitEntry]
    func searchCode(repo: Repository, branch: String, query: String, connection: BitbucketConnection?) async throws -> [CodeSearchMatch]
    func testConnection(_ connection: BitbucketConnection, token: String) async throws
}

actor LiveBitbucketService: BitbucketRepositoryProviding {
    private let session: URLSession
    private var fileCache: [String: String] = [:]
    private var treeCache: [String: [String]] = [:]

    init(session: URLSession = .shared) {
        self.session = session
    }

    func testConnection(_ connection: BitbucketConnection, token: String) async throws {
        let request: URLRequest
        switch connection.hostType {
        case .server:
            let path = connection.workspaceOrProject.isEmpty
                ? "/rest/api/1.0/repos?limit=1"
                : "/rest/api/1.0/projects/\(encodePath(connection.workspaceOrProject))/repos?limit=1"
            request = try buildRequest(connection: connection, token: token, pathAndQuery: path)
        case .cloud:
            let workspace = connection.workspaceOrProject.trimmingCharacters(in: .whitespacesAndNewlines)
            let path = workspace.isEmpty
                ? "/2.0/user"
                : "/2.0/repositories/\(encodePath(workspace))?pagelen=1"
            request = try buildRequest(connection: connection, token: token, pathAndQuery: path)
        }
        _ = try await execute(request)
    }

    func listRepositories(for connection: BitbucketConnection) async throws -> [Repository] {
        guard let token = KeychainStore.load(forKey: connection.keychainKey), !token.isEmpty else {
            throw BitbucketError.missingCredentials
        }

        switch connection.hostType {
        case .server:
            let project = connection.workspaceOrProject.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseEndpoint = project.isEmpty
                ? "/rest/api/1.0/repos"
                : "/rest/api/1.0/projects/\(encodePath(project))/repos"

            var collected: [ServerRepoItem] = []
            var start = 0
            var pages = 0

            while pages < 10 {
                let endpoint = "\(baseEndpoint)?limit=100&start=\(start)"
                let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
                let decoded = try JSONDecoder().decode(ServerRepoPage.self, from: data)
                collected.append(contentsOf: decoded.values)
                if decoded.isLastPage ?? true { break }
                guard let nextStart = decoded.nextPageStart else { break }
                start = nextStart
                pages += 1
            }

            return collected.map { item in
                Repository(
                    id: "\(connection.id.uuidString):\(item.project.key)/\(item.slug)",
                    slug: item.slug,
                    name: item.name,
                    projectKey: item.project.key,
                    description: item.description ?? "Bitbucket Server repository",
                    defaultBranch: "main",
                    activeBranch: "main",
                    language: "Code",
                    updatedLabel: "Live",
                    commitCount: 0,
                    connectionID: connection.id,
                    sourceLabel: "\(item.project.key) / \(connection.displayName)",
                    isDemo: false
                )
            }

        case .cloud:
            let workspace = connection.workspaceOrProject.trimmingCharacters(in: .whitespacesAndNewlines)
            var nextURL: String? = "https://api.bitbucket.org/2.0/repositories/\(encodePath(workspace))?pagelen=100"
            var collected: [CloudRepoItem] = []
            var pages = 0

            while let urlString = nextURL, pages < 10 {
                let data = try await execute(try buildAbsoluteRequest(connection: connection, token: token, fullURLString: urlString))
                let decoded = try JSONDecoder().decode(CloudRepoPage.self, from: data)
                collected.append(contentsOf: decoded.values)
                nextURL = decoded.next
                pages += 1
            }

            return collected.map { item in
                let branch = item.mainbranch?.name ?? "main"
                return Repository(
                    id: "\(connection.id.uuidString):\(workspace)/\(item.slug)",
                    slug: item.slug,
                    name: item.name,
                    projectKey: item.project?.key ?? workspace,
                    description: item.description.isEmpty ? "Bitbucket Cloud repository" : item.description,
                    defaultBranch: branch,
                    activeBranch: branch,
                    language: item.language.isEmpty ? "Code" : item.language,
                    updatedLabel: formatISODate(item.updated_on),
                    commitCount: 0,
                    connectionID: connection.id,
                    sourceLabel: "\(workspace) / Cloud",
                    isDemo: false
                )
            }
        }
    }

    func listBranches(repo: Repository, connection: BitbucketConnection?) async throws -> [String] {
        guard let connection else { return [repo.activeBranch] }
        let token = try requireToken(for: connection)

        switch connection.hostType {
        case .server:
            var names: [String] = []
            var start = 0
            var pages = 0

            while pages < 6 {
                let path = "/rest/api/1.0/projects/\(encodePath(repo.projectKey))/repos/\(encodePath(repo.slug))/branches?limit=100&start=\(start)"
                let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: path))
                let decoded = try JSONDecoder().decode(ServerBranchPage.self, from: data)
                names.append(contentsOf: decoded.values.map(\.displayId))
                if decoded.isLastPage ?? true { break }
                guard let nextStart = decoded.nextPageStart else { break }
                start = nextStart
                pages += 1
            }
            return names.isEmpty ? [repo.activeBranch] : names

        case .cloud:
            let workspace = connection.workspaceOrProject
            let path = "/2.0/repositories/\(encodePath(workspace))/\(encodePath(repo.slug))/refs/branches?pagelen=100"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: path))
            let decoded = try JSONDecoder().decode(CloudBranchPage.self, from: data)
            return decoded.values.map(\.name)
        }
    }

    func listAllFilePaths(repo: Repository, branch: String, connection: BitbucketConnection?) async throws -> [String] {
        guard let connection else { return [] }
        let cacheKey = "\(repo.id):\(branch)"
        if let cached = treeCache[cacheKey] {
            return cached
        }

        let token = try requireToken(for: connection)
        switch connection.hostType {
        case .server:
            let encodedBranch = encodeQuery(branch)
            var collected: [String] = []
            var start = 0
            var pages = 0

            while pages < 8 {
                let path = "/rest/api/1.0/projects/\(encodePath(repo.projectKey))/repos/\(encodePath(repo.slug))/files?at=\(encodedBranch)&limit=1000&start=\(start)"
                let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: path))
                let decoded = try JSONDecoder().decode(ServerFilesPage.self, from: data)
                collected.append(contentsOf: decoded.values)
                if decoded.isLastPage ?? true { break }
                guard let nextStart = decoded.nextPageStart else { break }
                start = nextStart
                pages += 1
            }
            treeCache[cacheKey] = collected
            return collected

        case .cloud:
            let workspace = connection.workspaceOrProject
            let path = "/2.0/repositories/\(encodePath(workspace))/\(encodePath(repo.slug))/src/\(encodePath(branch))/?pagelen=100"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: path))
            let decoded = try JSONDecoder().decode(CloudSrcPage.self, from: data)
            let paths = decoded.values.map(\.path)
            treeCache[cacheKey] = paths
            return paths
        }
    }

    func listFiles(repo: Repository, branch: String, directoryPath: String, connection: BitbucketConnection?) async throws -> [RepoFileNode] {
        guard let connection else { return [] }
        let token = try requireToken(for: connection)
        let cleanDir = directoryPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        switch connection.hostType {
        case .server:
            let encodedBranch = encodeQuery(branch)
            let encodedDirPath = cleanDir.isEmpty
                ? ""
                : "/" + cleanDir.split(separator: "/").map { encodePath(String($0)) }.joined(separator: "/")

            var nodes: [RepoFileNode] = []
            var start = 0
            var pages = 0

            while pages < 10 {
                let endpoint = "/rest/api/1.0/projects/\(encodePath(repo.projectKey))/repos/\(encodePath(repo.slug))/browse\(encodedDirPath)?at=\(encodedBranch)&limit=500&start=\(start)"
                let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
                let decoded = try JSONDecoder().decode(ServerBrowseResponse.self, from: data)
                if let children = decoded.children {
                    for entry in children.values {
                        let name = entry.path.name ?? entry.path.components?.last ?? entry.path.toString
                        let fullPath = cleanDir.isEmpty ? name : "\(cleanDir)/\(name)"
                        nodes.append(RepoFileNode(
                            name: name,
                            path: fullPath,
                            isDirectory: entry.type.uppercased() == "DIRECTORY",
                            lineCount: nil
                        ))
                    }
                    if children.isLastPage ?? true { break }
                    guard let nextStart = children.nextPageStart else { break }
                    start = nextStart
                    pages += 1
                } else {
                    break
                }
            }

            return nodes.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }

        case .cloud:
            let workspace = connection.workspaceOrProject
            let suffix = cleanDir.isEmpty ? "" : "\(cleanDir)/"
            var nextURL: String? = "https://api.bitbucket.org/2.0/repositories/\(encodePath(workspace))/\(encodePath(repo.slug))/src/\(encodePath(branch))/\(suffix)?pagelen=100"
            var nodes: [RepoFileNode] = []
            var pages = 0

            while let urlString = nextURL, pages < 10 {
                let data = try await execute(try buildAbsoluteRequest(connection: connection, token: token, fullURLString: urlString))
                let decoded = try JSONDecoder().decode(CloudSrcPage.self, from: data)
                for item in decoded.values {
                    let name = (item.path as NSString).lastPathComponent
                    nodes.append(RepoFileNode(
                        name: name,
                        path: item.path,
                        isDirectory: item.type == "commit_directory",
                        lineCount: nil
                    ))
                }
                nextURL = decoded.next
                pages += 1
            }

            return nodes.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    func readFile(repo: Repository, branch: String, path: String, connection: BitbucketConnection?) async throws -> String {
        guard let connection else { throw BitbucketError.missingCredentials }
        let cacheKey = "\(repo.id):\(branch):\(path)"
        if let cached = fileCache[cacheKey] {
            return cached
        }

        let token = try requireToken(for: connection)
        let request: URLRequest

        switch connection.hostType {
        case .server:
            let encodedBranch = encodeQuery(branch)
            let encodedFilePath = path.split(separator: "/").map { encodePath(String($0)) }.joined(separator: "/")
            let endpoint = "/rest/api/1.0/projects/\(encodePath(repo.projectKey))/repos/\(encodePath(repo.slug))/raw/\(encodedFilePath)?at=\(encodedBranch)"
            request = try buildRequest(connection: connection, token: token, pathAndQuery: endpoint)

        case .cloud:
            let workspace = connection.workspaceOrProject
            let encodedFilePath = path.split(separator: "/").map { encodePath(String($0)) }.joined(separator: "/")
            let endpoint = "/2.0/repositories/\(encodePath(workspace))/\(encodePath(repo.slug))/src/\(encodePath(branch))/\(encodedFilePath)"
            request = try buildRequest(connection: connection, token: token, pathAndQuery: endpoint)
        }

        let data = try await execute(request)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw BitbucketError.decodingFailed
        }
        fileCache[cacheKey] = text
        return text
    }

    func listCommits(repo: Repository, branch: String, limit: Int, connection: BitbucketConnection?) async throws -> [CommitEntry] {
        guard let connection else { return [] }
        let token = try requireToken(for: connection)

        switch connection.hostType {
        case .server:
            let endpoint = "/rest/api/1.0/projects/\(encodePath(repo.projectKey))/repos/\(encodePath(repo.slug))/commits?until=\(encodeQuery(branch))&limit=\(limit)"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
            let decoded = try JSONDecoder().decode(ServerCommitPage.self, from: data)
            return decoded.values.map { item in
                let date = Date(timeIntervalSince1970: TimeInterval(item.authorTimestamp) / 1000.0)
                return CommitEntry(
                    id: item.id,
                    shortHash: item.displayId,
                    message: item.message.split(separator: "\n").first.map(String.init) ?? item.message,
                    author: item.author.displayName ?? item.author.name,
                    dateLabel: RelativeDateTimeFormatter.shortLabel(for: date)
                )
            }

        case .cloud:
            let workspace = connection.workspaceOrProject
            let endpoint = "/2.0/repositories/\(encodePath(workspace))/\(encodePath(repo.slug))/commits/\(encodePath(branch))?pagelen=\(limit)"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: endpoint))
            let decoded = try JSONDecoder().decode(CloudCommitPage.self, from: data)
            return decoded.values.map { item in
                CommitEntry(
                    id: item.hash,
                    shortHash: String(item.hash.prefix(7)),
                    message: item.message.split(separator: "\n").first.map(String.init) ?? item.message,
                    author: item.author.user?.display_name ?? item.author.raw,
                    dateLabel: formatISODate(item.date)
                )
            }
        }
    }

    func searchCode(repo: Repository, branch: String, query: String, connection: BitbucketConnection?) async throws -> [CodeSearchMatch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }

        let allPaths = try await listAllFilePaths(repo: repo, branch: branch, connection: connection)
        var matches: [CodeSearchMatch] = []

        let candidatePaths = allPaths.filter { !SecretFileGuard.isRestricted(path: $0) }.prefix(24)
        for path in candidatePaths {
            if matches.count >= 25 { break }
            if path.lowercased().contains(needle) {
                matches.append(CodeSearchMatch(path: path, lineNumber: 1, snippet: "Filename match: \(path)"))
            }
            if let content = try? await readFile(repo: repo, branch: branch, path: path, connection: connection) {
                let lines = content.components(separatedBy: .newlines)
                for (index, line) in lines.enumerated() {
                    if line.lowercased().contains(needle) {
                        matches.append(CodeSearchMatch(
                            path: path,
                            lineNumber: index + 1,
                            snippet: line.trimmingCharacters(in: .whitespaces)
                        ))
                        if matches.count >= 25 { break }
                    }
                }
            }
        }
        return matches
    }

    private func requireToken(for connection: BitbucketConnection) throws -> String {
        guard let token = KeychainStore.load(forKey: connection.keychainKey), !token.isEmpty else {
            throw BitbucketError.missingCredentials
        }
        return token
    }

    private func buildRequest(connection: BitbucketConnection, token: String, pathAndQuery: String) throws -> URLRequest {
        let hostBase = connection.hostType == .cloud ? "https://api.bitbucket.org" : connection.normalizedBaseURL
        return try buildAbsoluteRequest(connection: connection, token: token, fullURLString: hostBase + pathAndQuery)
    }

    private func buildAbsoluteRequest(connection: BitbucketConnection, token: String, fullURLString: String) throws -> URLRequest {
        guard let url = URL(string: fullURLString) else {
            throw BitbucketError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        if connection.hostType == .cloud && !connection.username.isEmpty {
            let pair = "\(connection.username):\(token)"
            let encoded = Data(pair.utf8).base64EncodedString()
            request.setValue("Basic \(encoded)", forHTTPHeaderField: "Authorization")
        } else {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func execute(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BitbucketError.decodingFailed
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw BitbucketError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let snippet = String(data: data.prefix(180), encoding: .utf8) ?? "Request failed"
            throw BitbucketError.httpStatus(http.statusCode, snippet)
        }
        return data
    }

    private func encodePath(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    private func encodeQuery(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
    }

    private func formatISODate(_ raw: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = parser.date(from: raw) {
            return RelativeDateTimeFormatter.shortLabel(for: date)
        }
        parser.formatOptions = [.withInternetDateTime]
        if let date = parser.date(from: raw) {
            return RelativeDateTimeFormatter.shortLabel(for: date)
        }
        return "Recent"
    }
}

private extension RelativeDateTimeFormatter {
    static func shortLabel(for date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct ServerRepoPage: Decodable {
    let values: [ServerRepoItem]
    let isLastPage: Bool?
    let nextPageStart: Int?
}

private struct ServerRepoItem: Decodable {
    let slug: String
    let name: String
    let description: String?
    let project: ServerProject
}

private struct ServerProject: Decodable {
    let key: String
}

private struct ServerBranchPage: Decodable {
    let values: [ServerBranchItem]
    let isLastPage: Bool?
    let nextPageStart: Int?
}

private struct ServerBranchItem: Decodable {
    let displayId: String
}

private struct ServerFilesPage: Decodable {
    let values: [String]
    let isLastPage: Bool?
    let nextPageStart: Int?
}

private struct ServerBrowseResponse: Decodable {
    let children: ServerBrowseChildren?
}

private struct ServerBrowseChildren: Decodable {
    let values: [ServerBrowseEntry]
    let isLastPage: Bool?
    let nextPageStart: Int?
}

private struct ServerBrowseEntry: Decodable {
    let path: ServerBrowsePath
    let type: String
}

private struct ServerBrowsePath: Decodable {
    let components: [String]?
    let name: String?
    let toString: String
}

private struct ServerCommitPage: Decodable {
    let values: [ServerCommitItem]
}

private struct ServerCommitItem: Decodable {
    let id: String
    let displayId: String
    let message: String
    let authorTimestamp: Int64
    let author: ServerAuthor
}

private struct ServerAuthor: Decodable {
    let name: String
    let displayName: String?
}

private struct CloudRepoPage: Decodable {
    let values: [CloudRepoItem]
    let next: String?
}

private struct CloudRepoItem: Decodable {
    let slug: String
    let name: String
    let description: String
    let language: String
    let updated_on: String
    let mainbranch: CloudMainBranch?
    let project: CloudProject?
}

private struct CloudMainBranch: Decodable {
    let name: String
}

private struct CloudProject: Decodable {
    let key: String
}

private struct CloudBranchPage: Decodable {
    let values: [CloudBranchItem]
}

private struct CloudBranchItem: Decodable {
    let name: String
}

private struct CloudSrcPage: Decodable {
    let values: [CloudSrcItem]
    let next: String?
}

private struct CloudSrcItem: Decodable {
    let path: String
    let type: String
}

private struct CloudCommitPage: Decodable {
    let values: [CloudCommitItem]
}

private struct CloudCommitItem: Decodable {
    let hash: String
    let message: String
    let date: String
    let author: CloudCommitAuthor
}

private struct CloudCommitAuthor: Decodable {
    let raw: String
    let user: CloudUser?
}

private struct CloudUser: Decodable {
    let display_name: String
}
