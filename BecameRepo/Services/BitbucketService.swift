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
            let path = project.isEmpty
                ? "/rest/api/1.0/repos?limit=100"
                : "/rest/api/1.0/projects/\(encodePath(project))/repos?limit=100"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: path))
            let decoded = try JSONDecoder().decode(ServerRepoPage.self, from: data)
            return decoded.values.map { item in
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
            let path = "/2.0/repositories/\(encodePath(workspace))?pagelen=50"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: path))
            let decoded = try JSONDecoder().decode(CloudRepoPage.self, from: data)
            return decoded.values.map { item in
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
            let path = "/rest/api/1.0/projects/\(encodePath(repo.projectKey))/repos/\(encodePath(repo.slug))/branches?limit=50"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: path))
            let decoded = try JSONDecoder().decode(ServerBranchPage.self, from: data)
            return decoded.values.map(\.displayId)

        case .cloud:
            let workspace = connection.workspaceOrProject
            let path = "/2.0/repositories/\(encodePath(workspace))/\(encodePath(repo.slug))/refs/branches?pagelen=50"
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
            let path = "/rest/api/1.0/projects/\(encodePath(repo.projectKey))/repos/\(encodePath(repo.slug))/files?at=\(encodedBranch)&limit=1000"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: path))
            let decoded = try JSONDecoder().decode(ServerFilesPage.self, from: data)
            treeCache[cacheKey] = decoded.values
            return decoded.values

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

        switch connection.hostType {
        case .server:
            let allPaths = try await listAllFilePaths(repo: repo, branch: branch, connection: connection)
            return buildDirectoryNodes(from: allPaths, inside: directoryPath)

        case .cloud:
            let workspace = connection.workspaceOrProject
            let cleanDir = directoryPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let suffix = cleanDir.isEmpty ? "" : "\(cleanDir)/"
            let path = "/2.0/repositories/\(encodePath(workspace))/\(encodePath(repo.slug))/src/\(encodePath(branch))/\(suffix)?pagelen=100"
            let data = try await execute(try buildRequest(connection: connection, token: token, pathAndQuery: path))
            let decoded = try JSONDecoder().decode(CloudSrcPage.self, from: data)
            let nodes = decoded.values.map { item in
                let name = (item.path as NSString).lastPathComponent
                return RepoFileNode(
                    name: name,
                    path: item.path,
                    isDirectory: item.type == "commit_directory",
                    lineCount: nil
                )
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
        guard let url = URL(string: hostBase + pathAndQuery) else {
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

    private func buildDirectoryNodes(from allPaths: [String], inside directoryPath: String) -> [RepoFileNode] {
        let prefix = directoryPath.isEmpty ? "" : (directoryPath.hasSuffix("/") ? directoryPath : "\(directoryPath)/")
        var directories = Set<String>()
        var files: [RepoFileNode] = []

        for fullPath in allPaths {
            guard fullPath.hasPrefix(prefix) else { continue }
            let remainder = String(fullPath.dropFirst(prefix.count))
            guard !remainder.isEmpty else { continue }

            if let slashIdx = remainder.firstIndex(of: "/") {
                let dirName = String(remainder[..<slashIdx])
                directories.insert(dirName)
            } else {
                files.append(RepoFileNode(name: remainder, path: fullPath, isDirectory: false, lineCount: nil))
            }
        }

        let dirNodes = directories.sorted().map { name in
            RepoFileNode(name: name, path: prefix + name, isDirectory: true, lineCount: nil)
        }
        let fileNodes = files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return dirNodes + fileNodes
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
}

private struct ServerBranchItem: Decodable {
    let displayId: String
}

private struct ServerFilesPage: Decodable {
    let values: [String]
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
