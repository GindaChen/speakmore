import Foundation

/// OpenAI-compatible API backend for the Secretary agent loop.
///
/// Uses `Bearer <token>` authentication and optional `x-session-key` header
/// for session continuity (modelled after the OpenClaw gateway pattern).
final class ClaudeAPIAgentRuntime: AgentRuntime {
    let name = "Claude API"

    // MARK: - Configuration (UserDefaults-backed)

    static var endpoint: String {
        get {
            (UserDefaults.standard.string(forKey: "claudeAPIEndpoint") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { UserDefaults.standard.set(newValue, forKey: "claudeAPIEndpoint") }
    }

    static var token: String {
        get {
            (UserDefaults.standard.string(forKey: "claudeAPIToken") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { UserDefaults.standard.set(newValue, forKey: "claudeAPIToken") }
    }

    static var model: String {
        get {
            let v = (UserDefaults.standard.string(forKey: "claudeAPIModel") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? "claude-sonnet-4-6" : v
        }
        set { UserDefaults.standard.set(newValue, forKey: "claudeAPIModel") }
    }

    // MARK: - AgentRuntime conformance

    var isAvailable: Bool {
        !Self.endpoint.isEmpty && !Self.token.isEmpty
    }

    var availabilityDescription: String {
        if Self.endpoint.isEmpty {
            return "Claude API endpoint not configured. Set the gateway URL in Settings."
        }
        if Self.token.isEmpty {
            return "Claude API token not configured. Set the auth token in Settings."
        }
        return "Using Claude API at \(Self.endpoint)"
    }

    func makeSession(systemPrompt: String, workingDirectory: String) -> AgentRuntimeSession {
        AgentRuntimeSession(systemPrompt: systemPrompt, workingDirectory: workingDirectory)
    }

    // MARK: - Send message (multi-turn within a session)

    func sendMessage(
        _ text: String,
        in session: AgentRuntimeSession,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard isAvailable else {
            completion(.failure(RuntimeError.unavailable(availabilityDescription)))
            return
        }

        session.history.append(.init(role: .user, content: text))

        let messages = buildMessages(session: session)
        callChatCompletions(
            messages: messages,
            systemPrompt: session.systemPrompt,
            sessionKey: session.backendSessionID
        ) { result in
            switch result {
            case .success(let reply):
                session.history.append(.init(role: .assistant, content: reply))
                completion(.success(reply))
            case .failure(let error):
                // Remove the failed user message so history stays consistent
                if session.history.last?.role == .user {
                    session.history.removeLast()
                }
                completion(.failure(error))
            }
        }
    }

    // MARK: - One-shot

    func runOneShot(
        userPrompt: String,
        systemPrompt: String,
        workingDirectory: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard isAvailable else {
            completion(.failure(RuntimeError.unavailable(availabilityDescription)))
            return
        }

        let messages: [[String: String]] = [
            ["role": "user", "content": userPrompt]
        ]
        callChatCompletions(
            messages: messages,
            systemPrompt: systemPrompt,
            sessionKey: nil,
            completion: completion
        )
    }

    // MARK: - Detached task

    func runDetachedTask(
        _ request: AgentRuntimeDetachedTaskRequest,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard isAvailable else {
            completion(.failure(RuntimeError.unavailable(availabilityDescription)))
            return
        }

        let sessionKey = UUID().uuidString
        let messages: [[String: String]] = [
            ["role": "user", "content": request.prompt]
        ]

        // Write JSONL header to log
        writeJSONLLine(to: request.claudeLogURL, type: "system", content: request.systemPrompt)

        callChatCompletions(
            messages: messages,
            systemPrompt: request.systemPrompt,
            sessionKey: sessionKey
        ) { [weak self] result in
            switch result {
            case .success(let reply):
                self?.writeJSONLLine(
                    to: request.claudeLogURL, type: "result",
                    content: reply, isError: false
                )

                // Also write to main log
                let logText = "[api-runtime] completed\nResult: \(reply)\n"
                self?.appendToLog(url: request.logURL, text: logText)

                completion(.success(reply))
            case .failure(let error):
                self?.writeJSONLLine(
                    to: request.claudeLogURL, type: "result",
                    content: error.localizedDescription, isError: true
                )
                completion(.failure(error))
            }
        }
    }

    // MARK: - HTTP

    private func callChatCompletions(
        messages: [[String: String]],
        systemPrompt: String,
        sessionKey: String?,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let baseURL = Self.endpoint.hasSuffix("/") ? String(Self.endpoint.dropLast()) : Self.endpoint
        guard let url = URL(string: "\(baseURL)/v1/chat/completions") else {
            completion(.failure(RuntimeError.invalidEndpoint))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(Self.token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 120

        if let sessionKey {
            request.setValue(sessionKey, forHTTPHeaderField: "x-session-key")
        }

        // Build messages array with system prompt as first message
        var allMessages: [[String: String]] = [
            ["role": "system", "content": systemPrompt]
        ]
        allMessages.append(contentsOf: messages)

        let body: [String: Any] = [
            "model": Self.model,
            "messages": allMessages,
            "stream": false
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            completion(.failure(RuntimeError.serializationError))
            return
        }
        request.httpBody = bodyData

        print("[ClaudeAPI] POST \(url.absoluteString) model=\(Self.model) messages=\(allMessages.count)")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                completion(.failure(error))
                return
            }
            guard let httpResp = response as? HTTPURLResponse else {
                completion(.failure(RuntimeError.noResponse))
                return
            }
            guard httpResp.statusCode == 200, let data else {
                let msg = data.flatMap { String(data: $0, encoding: .utf8) }
                    ?? "HTTP \(httpResp.statusCode)"
                completion(.failure(RuntimeError.httpError(msg)))
                return
            }

            // Parse OpenAI-compatible chat completion response
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let choices = json["choices"] as? [[String: Any]],
               let first = choices.first,
               let message = first["message"] as? [String: Any],
               let content = message["content"] as? String {
                completion(.success(content))
                return
            }

            let raw = String(data: data, encoding: .utf8) ?? ""
            completion(.failure(RuntimeError.httpError("Parse error: \(raw.prefix(200))")))
        }.resume()
    }

    // MARK: - Helpers

    private func buildMessages(session: AgentRuntimeSession) -> [[String: String]] {
        session.history.map { msg in
            ["role": msg.role.rawValue, "content": msg.content]
        }
    }

    private func writeJSONLLine(
        to url: URL?,
        type: String,
        content: String,
        isError: Bool = false
    ) {
        guard let url else { return }
        var entry: [String: Any] = ["type": type]
        if type == "result" {
            entry["result"] = content
            entry["is_error"] = isError
        } else {
            entry["content"] = content
        }
        guard let data = try? JSONSerialization.data(withJSONObject: entry),
              let line = String(data: data, encoding: .utf8) else { return }
        appendToLog(url: url, text: line + "\n")
    }

    private func appendToLog(url: URL, text: String) {
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            if let data = text.data(using: .utf8) {
                handle.write(data)
            }
            try? handle.close()
        } else {
            try? text.write(to: url, atomically: false, encoding: .utf8)
        }
    }

    // MARK: - Errors

    enum RuntimeError: LocalizedError {
        case unavailable(String)
        case invalidEndpoint
        case serializationError
        case noResponse
        case httpError(String)

        var errorDescription: String? {
            switch self {
            case .unavailable(let reason): return reason
            case .invalidEndpoint: return "Invalid Claude API endpoint URL."
            case .serializationError: return "Failed to serialize API request."
            case .noResponse: return "No response from Claude API."
            case .httpError(let msg): return "Claude API error: \(msg)"
            }
        }
    }
}
