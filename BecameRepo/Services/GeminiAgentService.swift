import Foundation

enum GeminiAgentError: LocalizedError {
    case invalidEndpoint
    case apiError(Int, String)
    case modelUnavailable(model: String, suggested: String?)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Gemini API endpoint could not be built."
        case let .apiError(code, message):
            return "Gemini API error (\(code)): \(Self.readableMessage(from: message))"
        case let .modelUnavailable(model, suggested):
            if let suggested {
                return "Model \(model) is no longer available. Switch to \(suggested) in Settings."
            }
            return "Model \(model) is no longer available. Pick another model in Settings."
        case .emptyResponse:
            return "Gemini returned an empty response."
        }
    }

    static func readableMessage(from raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = json["error"] as? [String: Any],
              let message = error["message"] as? String else {
            return raw
        }
        return message
    }
}

final class GeminiAgentService {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func listAvailableModels(apiKey: String) async throws -> [String] {
        var collected: [String] = []
        var pageToken: String?
        var pages = 0

        repeat {
            var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models")
            var query = [
                URLQueryItem(name: "key", value: apiKey),
                URLQueryItem(name: "pageSize", value: "200")
            ]
            if let pageToken {
                query.append(URLQueryItem(name: "pageToken", value: pageToken))
            }
            components?.queryItems = query
            guard let url = components?.url else { throw GeminiAgentError.invalidEndpoint }

            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw GeminiAgentError.emptyResponse }
            guard (200...299).contains(http.statusCode) else {
                let message = String(data: data.prefix(600), encoding: .utf8) ?? "Request failed"
                throw GeminiAgentError.apiError(http.statusCode, message)
            }

            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw GeminiAgentError.emptyResponse
            }
            let models = json["models"] as? [[String: Any]] ?? []
            for model in models {
                guard let name = model["name"] as? String,
                      let methods = model["supportedGenerationMethods"] as? [String],
                      methods.contains("generateContent") else { continue }
                let id = name.replacingOccurrences(of: "models/", with: "")
                let lower = id.lowercased()
                let excluded = ["embedding", "tts", "image", "audio", "live", "aqa", "vision", "robotics", "computer-use"]
                guard lower.hasPrefix("gemini"), !excluded.contains(where: { lower.contains($0) }) else { continue }
                collected.append(id)
            }
            pageToken = json["nextPageToken"] as? String
            pages += 1
        } while pageToken != nil && pages < 5

        return Array(Set(collected)).sorted { lhs, rhs in
            lhs.localizedStandardCompare(rhs) == .orderedDescending
        }
    }

    private func detectUnavailableModel(statusCode: Int, body: String, model: String) -> GeminiAgentError? {
        guard statusCode == 404 || statusCode == 400 else { return nil }
        let message = GeminiAgentError.readableMessage(from: body)
        let lower = message.lowercased()
        let signals = ["no longer available", "is not found", "not supported for generatecontent", "deprecated"]
        guard signals.contains(where: { lower.contains($0) }) else { return nil }

        var suggested: String?
        if let regex = try? NSRegularExpression(pattern: #"models/([A-Za-z0-9.\-]+)"#) {
            let range = NSRange(message.startIndex..., in: message)
            let ids = regex.matches(in: message, range: range).compactMap { match -> String? in
                guard let r = Range(match.range(at: 1), in: message) else { return nil }
                return String(message[r]).trimmingCharacters(in: CharacterSet(charactersIn: "."))
            }
            suggested = ids.first(where: { $0 != model })
        }
        return .modelUnavailable(model: model, suggested: suggested)
    }

    func runTurn(
        prompt: String,
        history: [AgentMessage],
        repo: Repository,
        branch: String,
        openFilePath: String?,
        selection: CodeSelectionContext?,
        model: String,
        apiKey: String?,
        provider: BitbucketRepositoryProviding,
        connection: BitbucketConnection?,
        onTraceUpdate: @MainActor @escaping ([ToolTraceStep]) -> Void
    ) async throws -> AgentMessage {
        let cleanKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if cleanKey.isEmpty {
            return await runOfflineDemoTurn(
                prompt: prompt,
                repo: repo,
                branch: branch,
                openFilePath: openFilePath,
                selection: selection,
                provider: provider,
                connection: connection,
                onTraceUpdate: onTraceUpdate
            )
        }

        return try await runLiveGeminiTurn(
            prompt: prompt,
            history: history,
            repo: repo,
            branch: branch,
            openFilePath: openFilePath,
            selection: selection,
            model: model,
            apiKey: cleanKey,
            provider: provider,
            connection: connection,
            onTraceUpdate: onTraceUpdate
        )
    }

    private func runLiveGeminiTurn(
        prompt: String,
        history: [AgentMessage],
        repo: Repository,
        branch: String,
        openFilePath: String?,
        selection: CodeSelectionContext?,
        model: String,
        apiKey: String,
        provider: BitbucketRepositoryProviding,
        connection: BitbucketConnection?,
        onTraceUpdate: @MainActor @escaping ([ToolTraceStep]) -> Void
    ) async throws -> AgentMessage {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)") else {
            throw GeminiAgentError.invalidEndpoint
        }

        var contents: [[String: Any]] = []
        for msg in history.suffix(6) where !msg.isError {
            contents.append([
                "role": msg.role == .user ? "user" : "model",
                "parts": [["text": msg.text]]
            ])
        }

        var enrichedPrompt = prompt
        if let selection {
            enrichedPrompt += "\n\nSelected code (\(selection.filePath):\(selection.startLine)-\(selection.endLine)):\n```\n\(selection.excerpt)\n```"
        } else if let openFilePath {
            enrichedPrompt += "\n\nCurrently viewing file: \(openFilePath)"
        }

        contents.append([
            "role": "user",
            "parts": [["text": enrichedPrompt]]
        ])

        let systemText = """
        You are the code-reading assistant inside Became Repo for iPhone.
        Repository: \(repo.name) (branch: \(branch)).
        Use the read-only tools (list_files, search_code, read_file, list_commits) to inspect the actual codebase before answering.
        Be direct and concise. Always cite exact file paths with line numbers using the format path/to/file.ext:42 so the user can tap them to jump directly to the line.
        Never fabricate file paths or line numbers.
        """

        let tools: [[String: Any]] = [[
            "functionDeclarations": [
                [
                    "name": "list_files",
                    "description": "List all file paths in the active Bitbucket repository branch.",
                    "parameters": [
                        "type": "OBJECT",
                        "properties": [
                            "prefix": [
                                "type": "STRING",
                                "description": "Optional folder prefix to filter paths."
                            ]
                        ]
                    ]
                ],
                [
                    "name": "search_code",
                    "description": "Search for a symbol, function name, or keyword across repository files.",
                    "parameters": [
                        "type": "OBJECT",
                        "properties": [
                            "query": [
                                "type": "STRING",
                                "description": "Keyword or identifier to search for."
                            ]
                        ],
                        "required": ["query"]
                    ]
                ],
                [
                    "name": "read_file",
                    "description": "Read a file with line numbers from the repository.",
                    "parameters": [
                        "type": "OBJECT",
                        "properties": [
                            "path": [
                                "type": "STRING",
                                "description": "Repository-relative file path."
                            ],
                            "start_line": [
                                "type": "INTEGER",
                                "description": "Optional 1-based starting line number."
                            ],
                            "end_line": [
                                "type": "INTEGER",
                                "description": "Optional 1-based ending line number."
                            ]
                        ],
                        "required": ["path"]
                    ]
                ],
                [
                    "name": "list_commits",
                    "description": "Read recent commit history on the active branch.",
                    "parameters": [
                        "type": "OBJECT",
                        "properties": [
                            "limit": [
                                "type": "INTEGER",
                                "description": "Number of commits to return (max 15)."
                            ]
                        ]
                    ]
                ]
            ]
        ]]

        var traces: [ToolTraceStep] = []
        let maxRounds = 8

        for _ in 0..<maxRounds {
            let payload: [String: Any] = [
                "systemInstruction": ["parts": [["text": systemText]]],
                "contents": contents,
                "tools": tools,
                "generationConfig": [
                    "temperature": 0.2
                ]
            ]

            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 45
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)

            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw GeminiAgentError.emptyResponse
            }
            guard (200...299).contains(http.statusCode) else {
                let message = String(data: data.prefix(1200), encoding: .utf8) ?? "Request failed"
                if let unavailable = detectUnavailableModel(statusCode: http.statusCode, body: message, model: model) {
                    throw unavailable
                }
                throw GeminiAgentError.apiError(http.statusCode, message)
            }

            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = json["candidates"] as? [[String: Any]],
                  let firstCandidate = candidates.first,
                  let content = firstCandidate["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else {
                throw GeminiAgentError.emptyResponse
            }

            let functionCalls = parts.compactMap { $0["functionCall"] as? [String: Any] }
            if functionCalls.isEmpty {
                let answer = parts.compactMap { $0["text"] as? String }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let finalText = answer.isEmpty ? "No response text was returned." : answer
                let knownPaths = (try? await provider.listAllFilePaths(repo: repo, branch: branch, connection: connection)) ?? []
                let citations = extractCitations(from: finalText, knownPaths: knownPaths)
                return AgentMessage(role: .assistant, text: finalText, traces: traces, citations: citations)
            }

            contents.append(content)
            var responseParts: [[String: Any]] = []

            for call in functionCalls {
                let name = call["name"] as? String ?? "unknown"
                let args = call["args"] as? [String: Any] ?? [:]
                let summary = summarizeToolArgs(name: name, args: args)

                let stepIndex = traces.count
                traces.append(ToolTraceStep(toolName: name, argumentSummary: summary, durationMs: nil, status: .running))
                await onTraceUpdate(traces)

                let started = Date()
                let (resultObject, status) = await executeTool(
                    name: name,
                    args: args,
                    repo: repo,
                    branch: branch,
                    provider: provider,
                    connection: connection
                )
                let elapsedMs = max(1, Int(Date().timeIntervalSince(started) * 1000))
                traces[stepIndex].durationMs = elapsedMs
                traces[stepIndex].status = status
                await onTraceUpdate(traces)

                responseParts.append([
                    "functionResponse": [
                        "name": name,
                        "response": resultObject
                    ]
                ])
            }

            contents.append([
                "role": "user",
                "parts": responseParts
            ])
        }

        contents.append([
            "role": "user",
            "parts": [["text": "You have gathered enough context. Provide your concise final answer now based on the tool results above, citing exact file paths with line numbers where available."]]
        ])

        let finalPayload: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemText]]],
            "contents": contents,
            "generationConfig": [
                "temperature": 0.2
            ]
        ]

        var finalRequest = URLRequest(url: url)
        finalRequest.httpMethod = "POST"
        finalRequest.timeoutInterval = 45
        finalRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        finalRequest.httpBody = try JSONSerialization.data(withJSONObject: finalPayload)

        if let (data, response) = try? await session.data(for: finalRequest),
           let http = response as? HTTPURLResponse,
           (200...299).contains(http.statusCode),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let candidates = json["candidates"] as? [[String: Any]],
           let content = candidates.first?["content"] as? [String: Any],
           let parts = content["parts"] as? [[String: Any]] {
            let answer = parts.compactMap { $0["text"] as? String }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !answer.isEmpty {
                let knownPaths = (try? await provider.listAllFilePaths(repo: repo, branch: branch, connection: connection)) ?? []
                let citations = extractCitations(from: answer, knownPaths: knownPaths)
                return AgentMessage(role: .assistant, text: answer, traces: traces, citations: citations)
            }
        }

        return AgentMessage(
            role: .assistant,
            text: "Reached tool-call limit before completing the answer. Narrow the question to a specific module or file.",
            traces: traces,
            citations: []
        )
    }

    private func executeTool(
        name: String,
        args: [String: Any],
        repo: Repository,
        branch: String,
        provider: BitbucketRepositoryProviding,
        connection: BitbucketConnection?
    ) async -> ([String: Any], ToolTraceStep.Status) {
        do {
            switch name {
            case "list_files":
                let prefix = ((args["prefix"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let nodes = try await provider.listFiles(repo: repo, branch: branch, directoryPath: prefix, connection: connection)
                let entries = nodes
                    .filter { !SecretFileGuard.isRestricted(path: $0.path) }
                    .prefix(150)
                    .map { $0.isDirectory ? "\($0.path)/" : $0.path }
                return (["entries": Array(entries)], .completed)

            case "search_code":
                let query = (args["query"] as? String) ?? ""
                let hits = try await provider.searchCode(repo: repo, branch: branch, query: query, connection: connection)
                let formatted = hits.prefix(20).map { [
                    "path": $0.path,
                    "line": $0.lineNumber,
                    "snippet": $0.snippet
                ] as [String: Any] }
                return (["matches": formatted], .completed)

            case "read_file":
                let path = (args["path"] as? String) ?? ""
                if SecretFileGuard.isRestricted(path: path) {
                    return (["error": "Blocked by Secret File Guard: \(path)"], .blocked)
                }
                let content = try await provider.readFile(repo: repo, branch: branch, path: path, connection: connection)
                let lines = content.components(separatedBy: .newlines)
                let start = max(1, (args["start_line"] as? Int) ?? 1)
                let end = min(lines.count, (args["end_line"] as? Int) ?? min(lines.count, start + 140))
                let numbered = (start...max(start, end)).compactMap { idx -> String? in
                    guard idx - 1 < lines.count else { return nil }
                    return "\(idx): \(lines[idx - 1])"
                }.joined(separator: "\n")
                return (["path": path, "total_lines": lines.count, "content": numbered], .completed)

            case "list_commits":
                let limit = min(15, max(1, (args["limit"] as? Int) ?? 8))
                let commits = try await provider.listCommits(repo: repo, branch: branch, limit: limit, connection: connection)
                let rows = commits.map { [
                    "hash": $0.shortHash,
                    "author": $0.author,
                    "date": $0.dateLabel,
                    "message": $0.message
                ] }
                return (["commits": rows], .completed)

            default:
                return (["error": "Unknown tool: \(name)"], .failed)
            }
        } catch {
            return (["error": error.localizedDescription], .failed)
        }
    }

    private func runOfflineDemoTurn(
        prompt: String,
        repo: Repository,
        branch: String,
        openFilePath: String?,
        selection: CodeSelectionContext?,
        provider: BitbucketRepositoryProviding,
        connection: BitbucketConnection?,
        onTraceUpdate: @MainActor @escaping ([ToolTraceStep]) -> Void
    ) async -> AgentMessage {
        var traces: [ToolTraceStep] = []
        let keywords = extractSearchKeyword(from: prompt)

        traces.append(ToolTraceStep(toolName: "search_code", argumentSummary: keywords, durationMs: nil, status: .running))
        await onTraceUpdate(traces)
        let t0 = Date()
        let hits = (try? await provider.searchCode(repo: repo, branch: branch, query: keywords, connection: connection)) ?? []
        traces[0].durationMs = max(12, Int(Date().timeIntervalSince(t0) * 1000))
        traces[0].status = .completed
        await onTraceUpdate(traces)

        var targetPath = selection?.filePath ?? hits.first?.path ?? openFilePath
        if targetPath == nil {
            let paths = try? await provider.listAllFilePaths(repo: repo, branch: branch, connection: connection)
            targetPath = paths?.first
        }

        var citations: [CodeCitation] = []
        var summaryLines: [String] = []

        if let targetPath {
            traces.append(ToolTraceStep(toolName: "read_file", argumentSummary: targetPath, durationMs: nil, status: .running))
            await onTraceUpdate(traces)
            let t1 = Date()
            if SecretFileGuard.isRestricted(path: targetPath) {
                traces[1].status = .blocked
                traces[1].durationMs = 4
                await onTraceUpdate(traces)
                return AgentMessage(
                    role: .assistant,
                    text: "Reading \(targetPath) was blocked by the Secret File Guard.",
                    traces: traces,
                    citations: []
                )
            }

            let content = (try? await provider.readFile(repo: repo, branch: branch, path: targetPath, connection: connection)) ?? ""
            traces[1].durationMs = max(15, Int(Date().timeIntervalSince(t1) * 1000))
            traces[1].status = .completed
            await onTraceUpdate(traces)

            let lineCount = content.components(separatedBy: .newlines).count
            let focusLine = selection?.startLine ?? hits.first?.lineNumber ?? 1
            citations.append(CodeCitation(filePath: targetPath, lineNumber: focusLine))

            for hit in hits.dropFirst().prefix(2) {
                if !citations.contains(where: { $0.filePath == hit.path && $0.lineNumber == hit.lineNumber }) {
                    citations.append(CodeCitation(filePath: hit.path, lineNumber: hit.lineNumber))
                }
            }

            summaryLines.append("Inspected \(targetPath) (\(lineCount) lines) on branch \(branch).")
            if !hits.isEmpty {
                summaryLines.append("Found \(hits.count) matching reference(s) for \"\(keywords)\", starting at \(targetPath):\(focusLine).")
            } else if let selection {
                summaryLines.append("Reviewed selected range \(selection.referenceLabel). Add a Gemini API key in Settings to enable full LLM reasoning over this repository.")
            } else {
                summaryLines.append("Local tool inspection is active in preview mode. Add a Gemini API key in Settings for live Gemini explanations.")
            }
        } else {
            summaryLines.append("No readable source files were found on branch \(branch).")
        }

        return AgentMessage(
            role: .assistant,
            text: summaryLines.joined(separator: "\n\n"),
            traces: traces,
            citations: citations
        )
    }

    private func summarizeToolArgs(name: String, args: [String: Any]) -> String {
        switch name {
        case "list_files":
            let prefix = (args["prefix"] as? String) ?? ""
            return prefix.isEmpty ? "root" : prefix
        case "search_code":
            return (args["query"] as? String) ?? ""
        case "read_file":
            let path = (args["path"] as? String) ?? ""
            if let s = args["start_line"] as? Int, let e = args["end_line"] as? Int {
                return "\(path):\(s)-\(e)"
            }
            return path
        case "list_commits":
            let limit = (args["limit"] as? Int) ?? 8
            return "last \(limit)"
        default:
            return name
        }
    }

    private func extractSearchKeyword(from prompt: String) -> String {
        let stopWords: Set<String> = [
            "how", "what", "where", "when", "does", "this", "that", "with", "from",
            "about", "explain", "trace", "find", "show", "check", "repo", "repository",
            "bagaimana", "jelaskan", "cari", "dimana", "alur", "kode", "file",
            "tentang", "apakah", "singkat", "untuk", "yang", "dengan", "tolong", "konek", "test"
        ]
        let tokens = prompt
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 && !stopWords.contains($0.lowercased()) }
        return tokens.first ?? "func"
    }

    private func extractCitations(from text: String, knownPaths: [String]) -> [CodeCitation] {
        let pattern = #"([A-Za-z0-9_./-]+\.[A-Za-z0-9]+):(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsRange = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, range: nsRange)

        var seen = Set<String>()
        var results: [CodeCitation] = []

        for match in matches {
            guard let pathRange = Range(match.range(at: 1), in: text),
                  let lineRange = Range(match.range(at: 2), in: text),
                  let lineNumber = Int(text[lineRange]) else {
                continue
            }
            let rawPath = String(text[pathRange])
            let resolvedPath = knownPaths.first(where: { $0 == rawPath || $0.hasSuffix("/\(rawPath)") }) ?? rawPath
            let key = "\(resolvedPath):\(lineNumber)"
            if seen.insert(key).inserted {
                results.append(CodeCitation(filePath: resolvedPath, lineNumber: lineNumber))
            }
            if results.count >= 6 { break }
        }
        return results
    }
}
