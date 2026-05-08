import Foundation

/// Planning prompt construction, response parsing, and task refresh logic.
extension SecretaryService {
    struct ParsedPlanResponse: Equatable {
        let understanding: String?
        let tasks: [PlannedTaskSeed]
    }

    enum PlanningError: LocalizedError {
        case invalidEndpoint
        case serializationError
        case noResponse
        case httpError(String)

        var errorDescription: String? {
            switch self {
            case .invalidEndpoint:
                return "Invalid planning endpoint"
            case .serializationError:
                return "Failed to serialize planning request"
            case .noResponse:
                return "No response from planning API"
            case .httpError(let message):
                return "Planning API error: \(message)"
            }
        }
    }

    func triggerPlanning(force: Bool = false) {
        guard agentState != .planning else { return }
        guard !SecretaryService.effectivePlanningApiKey.isEmpty else {
            let providerLabel: String
            switch SecretaryService.planningProvider {
            case "openai-compatible": providerLabel = "an OpenAI-compatible"
            case "chatjimmy": providerLabel = "a ChatJimmy"
            default: providerLabel = "an Anthropic"
            }
            planningOutput = "Planning requires \(providerLabel) API key."
            print("[Secretary] No planning API key configured for provider: \(SecretaryService.planningProvider)")
            return
        }

        let context = currentPlanningContext()
        let planningPrompt = buildPlanningPrompt(context: context)
        let contextFingerprint = planningContextFingerprint(for: planningPrompt)
        guard force || contextFingerprint != lastPlannedContextFingerprint else {
            print("[Secretary] Planning skipped — context unchanged")
            return
        }

        agentState = .planning
        planningOutput = ""
        lastPlanningPrompt = planningPrompt

        print("[Secretary] Planning with \(transcriptBuffer.count) total segments, snapshotContextLength=\(context.count)")
        print("[Secretary] Planning prompt:\n\(planningPrompt)")
        print("[Secretary] Planning system prompt:\n\(effectiveSystemPrompt)")

        planningExecutor(planningPrompt, effectiveSystemPrompt) { [weak self] result in
            guard let self = self else { return }
            DispatchQueue.main.async {
                switch result {
                case .success(let response):
                    print("[Secretary] Planning response:\n\(response)")
                    self.planningOutput = response
                    let appliedChange = self.parseTasks(from: response)
                    print("[Secretary] Planning applied changes: \(appliedChange)")
                    self.lastPlannedContextFingerprint = contextFingerprint
                    self.agentState = .listening
                    self.replayPendingIntentIfNeeded()
                case .failure(let error):
                    self.planningOutput = "Error: \(error.localizedDescription)"
                    self.agentState = .listening
                    print("[Secretary] Planning error: \(error)")
                    self.replayPendingIntentIfNeeded()
                }
            }
        }
    }

    static func parsePlanResponse(from response: String) -> ParsedPlanResponse? {
        var jsonString = response
        if let start = response.range(of: "{"),
           let end = response.range(of: "}", options: .backwards) {
            jsonString = String(response[start.lowerBound..<end.upperBound])
        }

        guard let data = jsonString.data(using: .utf8) else { return nil }

        struct PlanResponse: Codable {
            let understanding: String?
            let tasks: [TaskItem]

            struct TaskItem: Codable {
                let id: String
                let title: String
                let description: String
            }
        }

        guard let plan = try? JSONDecoder().decode(PlanResponse.self, from: data) else {
            return nil
        }

        return ParsedPlanResponse(
            understanding: plan.understanding,
            tasks: plan.tasks.map { PlannedTaskSeed(title: $0.title, description: $0.description) }
        )
    }

    @discardableResult
    func refreshPendingTasks(with items: [PlannedTaskSeed]) -> Bool {
        let previousFingerprint = tasksStateFingerprint(tasks)
        let preservedTasks = tasks.filter { $0.status != .pending }
        let preservedFingerprints = Set(
            preservedTasks.map { taskFingerprint(title: $0.title, description: $0.description) }
        )

        var seenFingerprints = Set<String>()
        var refreshedPendingTasks: [SecretaryTask] = []

        for item in items {
            let fingerprint = taskFingerprint(title: item.title, description: item.description)
            guard seenFingerprints.insert(fingerprint).inserted else { continue }
            guard !preservedFingerprints.contains(fingerprint) else { continue }

            let task = SecretaryTask(
                id: UUID().uuidString,
                title: item.title,
                description: item.description,
                status: .pending,
                result: nil,
                createdAt: Date()
            )
            refreshedPendingTasks.append(task)
            print("[Secretary] Task: \(task.title)")
        }

        tasks = refreshedPendingTasks + preservedTasks
        return tasksStateFingerprint(tasks) != previousFingerprint
    }

    func addDemoTask() {
        let title = "Do literature survey of MLSys works"
        let description = """
        Review representative MLSys papers and summarize the main themes, benchmark setups, systems concerns, and open questions. Focus on concrete systems issues such as training efficiency, inference serving, scheduling, distributed execution, and MLOps.
        """
        let fingerprint = taskFingerprint(title: title, description: description)

        guard !tasks.contains(where: {
            taskFingerprint(title: $0.title, description: $0.description) == fingerprint
                && $0.status != .failed
        }) else {
            return
        }

        let task = SecretaryTask(
            id: UUID().uuidString,
            title: title,
            description: description,
            status: .pending,
            result: nil,
            createdAt: Date()
        )
        tasks.insert(task, at: 0)
        print("[Secretary] Demo task added: \(task.title)")
    }

    func replayPendingIntentIfNeeded() {
        guard triggerMode == .automatic else {
            pendingIntentReplayText = nil
            return
        }
        guard let replayText = pendingIntentReplayText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !replayText.isEmpty else {
            return
        }
        pendingIntentReplayText = nil
        print("[Secretary] Replaying skipped intent after planning for: \"\(replayText.prefix(60))\"")
        intentDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.checkIntent(triggerText: replayText)
        }
        intentDebounce = work
        DispatchQueue.global(qos: .utility)
            .asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    @discardableResult
    func parseTasks(from response: String) -> Bool {
        guard let plan = Self.parsePlanResponse(from: response) else {
            print("[Secretary] Failed to parse plan JSON: \(response.prefix(200))")
            return false
        }

        let previousUnderstanding = lastUnderstanding
        if let understanding = plan.understanding {
            lastUnderstanding = understanding
            print("[Secretary] Understanding: \(understanding)")
        }

        let plannedItems = plan.tasks.map {
            PlannedTaskSeed(title: $0.title, description: $0.description)
        }
        let tasksChanged = refreshPendingTasks(with: plannedItems)
        let understandingChanged = plan.understanding != nil
            && previousUnderstanding != lastUnderstanding
        return tasksChanged || understandingChanged
    }

    func taskFingerprint(title: String, description: String) -> String {
        title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func tasksStateFingerprint(_ tasks: [SecretaryTask]) -> String {
        tasks.map { task in
            let result = (task.result ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(task.status.rawValue)|\(taskFingerprint(title: task.title, description: task.description))|\(result)"
        }
        .joined(separator: "||")
    }

    func planningContextFingerprint(for context: String) -> String {
        context.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func buildPlanningPrompt(context: String) -> String {
        let taskStateBlock = planningTaskStateBlock()
        var prompt = """
        Current meeting/request context:
        \(context)

        Existing task state:
        \(taskStateBlock)

        Planning instructions:
        - Return valid JSON only.
        - Use the existing task state to avoid recreating work that already exists.
        - Preserve running and done tasks unless the user clearly changed direction.
        - Only create new tasks for genuinely new work.
        - If the request changed, refresh pending tasks to match the new plan.
        - If there is not enough information, return an empty tasks array with a short understanding.
        """

        // Digital Twin: include screen context so the planner knows what the user sees
        if let screenContext = lastScreenContext, !screenContext.isEmpty {
            prompt += """

            [Screen Context]
            The user's screen currently shows:
            \(screenContext)
            Use this to make tasks more specific and actionable based on what the user is working on.
            """
        }

        return prompt
    }

    func planningTaskStateBlock() -> String {
        if tasks.isEmpty {
            return "No existing tasks."
        }

        return tasks.map { task in
            let resultPreview = (task.result ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = resultPreview.isEmpty ? "" : " | result: \(resultPreview.prefix(80))"
            return "- [\(task.status.rawValue)] \(task.title): \(task.description)\(suffix)"
        }
        .joined(separator: "\n")
    }

    static func callPlanningClaude(
        apiKey: String,
        model: String,
        userMessage: String,
        systemPrompt: String,
        workingDirectory: String,
        timeout: TimeInterval = 120,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else {
            completion(.failure(PlanningError.invalidEndpoint))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.timeoutInterval = timeout

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 2048,
            "system": systemPrompt,
            "messages": [
                ["role": "user", "content": userMessage]
            ]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            completion(.failure(PlanningError.serializationError))
            return
        }
        request.httpBody = bodyData

        print("[Secretary] Calling planning API (\(model))")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }

            guard let httpResp = response as? HTTPURLResponse else {
                completion(.failure(PlanningError.noResponse))
                return
            }

            guard httpResp.statusCode == 200, let data = data else {
                let msg = data.flatMap { String(data: $0, encoding: .utf8) } ?? "HTTP \(httpResp.statusCode)"
                completion(.failure(PlanningError.httpError(msg)))
                return
            }

            struct ClaudeResponse: Codable {
                let content: [ContentBlock]

                struct ContentBlock: Codable {
                    let type: String
                    let text: String?
                }
            }

            guard let resp = try? JSONDecoder().decode(ClaudeResponse.self, from: data),
                  let text = resp.content.first?.text else {
                let raw = String(data: data, encoding: .utf8) ?? ""
                completion(.failure(PlanningError.httpError("Parse error: \(raw.prefix(200))")))
                return
            }

            completion(.success(text))
        }.resume()
    }

    static func callPlanningOpenAI(
        apiKey: String,
        model: String,
        endpoint: String,
        userMessage: String,
        systemPrompt: String,
        timeout: TimeInterval = 120,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let baseURL = endpoint.hasSuffix("/") ? String(endpoint.dropLast()) : endpoint
        guard let url = URL(string: "\(baseURL)/chat/completions") else {
            completion(.failure(PlanningError.invalidEndpoint))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = timeout

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 2048,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessage]
            ]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            completion(.failure(PlanningError.serializationError))
            return
        }
        request.httpBody = bodyData

        print("[Secretary] Calling OpenAI-compatible planning API (\(model)) at \(baseURL)")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }

            guard let httpResp = response as? HTTPURLResponse else {
                completion(.failure(PlanningError.noResponse))
                return
            }

            guard httpResp.statusCode == 200, let data = data else {
                let msg = data.flatMap { String(data: $0, encoding: .utf8) } ?? "HTTP \(httpResp.statusCode)"
                completion(.failure(PlanningError.httpError(msg)))
                return
            }

            struct OpenAIResponse: Codable {
                let choices: [Choice]

                struct Choice: Codable {
                    let message: Message
                }

                struct Message: Codable {
                    let content: String?
                }
            }

            guard let resp = try? JSONDecoder().decode(OpenAIResponse.self, from: data),
                  let text = resp.choices.first?.message.content else {
                let raw = String(data: data, encoding: .utf8) ?? ""
                completion(.failure(PlanningError.httpError("Parse error: \(raw.prefix(200))")))
                return
            }

            completion(.success(text))
        }.resume()
    }

    static func callPlanningChatJimmy(
        endpoint: String,
        model: String,
        userMessage: String,
        systemPrompt: String,
        timeout: TimeInterval = 120,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard let url = URL(string: endpoint) else {
            completion(.failure(PlanningError.invalidEndpoint))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = timeout

        // ChatJimmy format: combine system prompt into user message
        let combinedPrompt = """
        [System Instructions]
        \(systemPrompt)

        [User Request]
        \(userMessage)
        """

        let body: [String: Any] = [
            "messages": [["role": "user", "content": combinedPrompt]],
            "chatOptions": ["selectedModel": model]
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            completion(.failure(PlanningError.serializationError))
            return
        }
        request.httpBody = bodyData

        print("[Secretary] Calling ChatJimmy planning API (\(model)) at \(endpoint)")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }

            guard let httpResp = response as? HTTPURLResponse else {
                completion(.failure(PlanningError.noResponse))
                return
            }

            guard httpResp.statusCode == 200, let data = data else {
                let msg = data.flatMap { String(data: $0, encoding: .utf8) } ?? "HTTP \(httpResp.statusCode)"
                completion(.failure(PlanningError.httpError(msg)))
                return
            }

            guard var text = String(data: data, encoding: .utf8) else {
                completion(.failure(PlanningError.noResponse))
                return
            }

            // Strip <|stats|> suffix if present (same as intent path)
            if let statsIdx = text.range(of: "<|stats|>") {
                text = String(text[..<statsIdx.lowerBound])
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)

            completion(.success(text))
        }.resume()
    }
}
