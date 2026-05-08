import Foundation

final class ClaudeCodeAgentRuntime: AgentRuntime {
    let name = "Claude Code"

    struct DetachedTaskTemplateContext {
        let executablePath: String
        let workingDirectory: String
        let systemPrompt: String
        let model: String
        let prompt: String
    }

    private let executablePath: String?

    init(executablePath: String? = ClaudeCodeAgentRuntime.resolveExecutablePath()) {
        self.executablePath = executablePath
    }

    var isAvailable: Bool {
        executablePath != nil
    }

    var availabilityDescription: String {
        guard let executablePath else {
            return "Claude Code CLI is not available. Install the `claude` command or configure `claudeCodeExecutablePath`."
        }
        return "Using Claude Code at \(executablePath)"
    }

    func makeSession(systemPrompt: String, workingDirectory: String) -> AgentRuntimeSession {
        AgentRuntimeSession(systemPrompt: systemPrompt, workingDirectory: workingDirectory)
    }

    func sendMessage(
        _ text: String,
        in session: AgentRuntimeSession,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard let executablePath else {
            completion(.failure(RuntimeError.unavailable))
            return
        }

        let bootstrapPrompt: String
        let sessionID: String
        let useResume: Bool

        if let existing = session.backendSessionID {
            sessionID = existing
            bootstrapPrompt = text
            useResume = true
        } else {
            sessionID = UUID().uuidString
            session.backendSessionID = sessionID
            bootstrapPrompt = session.history.isEmpty
                ? text
                : renderConversationPrompt(history: session.history, newMessage: text)
            useResume = false
        }

        let arguments = buildSessionArguments(
            systemPrompt: session.systemPrompt,
            prompt: bootstrapPrompt,
            workingDirectory: session.workingDirectory,
            sessionID: sessionID,
            useResume: useResume
        )

        runProcess(
            executablePath: executablePath,
            arguments: arguments,
            workingDirectory: session.workingDirectory,
            onOutput: nil
        ) { result in
            switch result {
            case .success(let response):
                session.history.append(.init(role: .user, content: text))
                session.history.append(.init(role: .assistant, content: response))
                completion(.success(response))
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func runOneShot(
        userPrompt: String,
        systemPrompt: String,
        workingDirectory: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard let executablePath else {
            completion(.failure(RuntimeError.unavailable))
            return
        }

        let arguments = buildOneShotArguments(
            systemPrompt: systemPrompt,
            prompt: userPrompt,
            workingDirectory: workingDirectory
        )

        runProcess(
            executablePath: executablePath,
            arguments: arguments,
            workingDirectory: workingDirectory,
            onOutput: nil,
            completion: completion
        )
    }

    func runDetachedTask(
        _ request: AgentRuntimeDetachedTaskRequest,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard let executablePath else {
            completion(.failure(RuntimeError.unavailable))
            return
        }

        let claudeLogURL = request.claudeLogURL ?? DetachedProcessLauncher.defaultClaudeLogURL(for: request.logURL)
        let arguments = buildDetachedTaskArguments(
            systemPrompt: request.systemPrompt,
            prompt: request.prompt,
            workingDirectory: request.workingDirectory
        )
        DetachedProcessLauncher.launch(
            executablePath: executablePath,
            arguments: arguments,
            workingDirectory: request.workingDirectory,
            logURL: request.logURL,
            claudeLogURL: claudeLogURL,
            completion: { result in
                switch result {
                case .success(let logText):
                    let claudeOutput = (try? String(contentsOf: claudeLogURL, encoding: .utf8)) ?? ""
                    let parsedSource = claudeOutput.isEmpty ? logText : claudeOutput
                    if let parsedResult = Self.parseDetachedTaskResult(from: parsedSource) {
                        if parsedResult.isError {
                            let message = parsedResult.result?
                                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            completion(.failure(RuntimeError.processFailed(
                                message.isEmpty ? "Claude Code detached task failed." : message
                            )))
                        } else if let resultText = parsedResult.result?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                            !resultText.isEmpty {
                            completion(.success(resultText))
                        } else {
                            completion(.success(logText))
                        }
                    } else {
                        completion(.success(logText))
                    }
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        )
    }

    func debugDetachedTaskInvocation(_ request: AgentRuntimeDetachedTaskRequest) -> String? {
        guard let launchInfo = detachedTaskLaunchInfo(for: request) else { return nil }
        return DetachedProcessLauncher.debugInvocation(
            executablePath: launchInfo.executablePath,
            arguments: launchInfo.arguments,
            workingDirectory: request.workingDirectory,
            logURL: request.logURL,
            claudeLogURL: request.claudeLogURL ?? DetachedProcessLauncher.defaultClaudeLogURL(for: request.logURL)
        )
    }

    func detachedTaskLaunchInfo(for request: AgentRuntimeDetachedTaskRequest) -> (executablePath: String, arguments: [String])? {
        guard let context = detachedTaskTemplateContext(for: request) else { return nil }
        return (
            executablePath: context.executablePath,
            arguments: buildDetachedTaskArguments(context: context)
        )
    }

    func detachedTaskTemplateContext(for request: AgentRuntimeDetachedTaskRequest) -> DetachedTaskTemplateContext? {
        guard let executablePath else { return nil }
        return DetachedTaskTemplateContext(
            executablePath: executablePath,
            workingDirectory: request.workingDirectory,
            systemPrompt: request.systemPrompt,
            model: detachedTaskModel(),
            prompt: request.prompt
        )
    }

    private func buildOneShotArguments(
        systemPrompt: String,
        prompt: String,
        workingDirectory: String
    ) -> [String] {
        var arguments = [
            "-p",
            "--dangerously-skip-permissions",
            "--add-dir", workingDirectory,
            "--system-prompt", systemPrompt,
        ]

        let model = (UserDefaults.standard.string(forKey: "claudeModel") ?? "claude-sonnet-4-6")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.isEmpty {
            arguments.append(contentsOf: ["--model", model])
        }

        arguments.append(prompt)
        return arguments
    }

    private func buildDetachedTaskArguments(
        context: DetachedTaskTemplateContext
    ) -> [String] {
        var arguments = [
            "-p",
            "--dangerously-skip-permissions",
            "--add-dir", context.workingDirectory,
            "--system-prompt", context.systemPrompt,
        ]

        if !context.model.isEmpty {
            arguments.append(contentsOf: ["--model", context.model])
        }

        arguments.append(contentsOf: ["--output-format", "stream-json", "--verbose"])
        arguments.append(context.prompt)
        return arguments
    }

    private func buildDetachedTaskArguments(
        systemPrompt: String,
        prompt: String,
        workingDirectory: String
    ) -> [String] {
        buildDetachedTaskArguments(
            context: DetachedTaskTemplateContext(
                executablePath: executablePath ?? "",
                workingDirectory: workingDirectory,
                systemPrompt: systemPrompt,
                model: detachedTaskModel(),
                prompt: prompt
            )
        )
    }

    private func detachedTaskModel() -> String {
        (UserDefaults.standard.string(forKey: "claudeModel") ?? "claude-sonnet-4-6")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseDetachedTaskResult(from output: String) -> (result: String?, isError: Bool)? {
        var finalResult: (result: String?, isError: Bool)?

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.first == "{",
                  let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = json["type"] as? String,
                  type == "result" else {
                continue
            }

            finalResult = (
                result: json["result"] as? String,
                isError: json["is_error"] as? Bool ?? false
            )
        }

        return finalResult
    }

    private func buildSessionArguments(
        systemPrompt: String,
        prompt: String,
        workingDirectory: String,
        sessionID: String,
        useResume: Bool
    ) -> [String] {
        var arguments = [
            "-p",
            "--dangerously-skip-permissions",
            "--add-dir", workingDirectory,
        ]

        let model = (UserDefaults.standard.string(forKey: "claudeModel") ?? "claude-sonnet-4-6")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.isEmpty {
            arguments.append(contentsOf: ["--model", model])
        }

        if useResume {
            arguments.append(contentsOf: ["--resume", sessionID])
        } else {
            arguments.append(contentsOf: ["--session-id", sessionID])
            arguments.append(contentsOf: ["--system-prompt", systemPrompt])
        }

        arguments.append(prompt)
        return arguments
    }

    private func renderConversationPrompt(
        history: [AgentRuntimeMessage],
        newMessage: String
    ) -> String {
        guard !history.isEmpty else {
            return newMessage
        }

        var lines = ["Continue this conversation using the prior turns as context."]
        lines.append("")
        lines.append("Conversation so far:")

        for message in history {
            let role = message.role == .user ? "User" : "Assistant"
            lines.append("\(role): \(message.content)")
        }

        lines.append("")
        lines.append("New user message:")
        lines.append(newMessage)
        lines.append("")
        lines.append("Reply as the assistant.")
        return lines.joined(separator: "\n")
    }

    private func runProcess(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
        onOutput: ((String) -> Void)?,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            let stdout = Pipe()
            let stderr = Pipe()

            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            process.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)
            process.standardOutput = stdout
            process.standardError = stderr

            var outputData = Data()
            var errorData = Data()

            let outputLock = NSLock()

            stdout.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                outputLock.lock()
                outputData.append(data)
                outputLock.unlock()
                if let chunk = String(data: data, encoding: .utf8), !chunk.isEmpty {
                    onOutput?(chunk)
                }
            }

            stderr.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                outputLock.lock()
                errorData.append(data)
                outputLock.unlock()
                if let chunk = String(data: data, encoding: .utf8), !chunk.isEmpty {
                    onOutput?(chunk)
                }
            }

            do {
                try process.run()
                onOutput?("[runtime] process started (pid \(process.processIdentifier))\n")
                process.waitUntilExit()
            } catch {
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                onOutput?("[runtime] failed to start process: \(error.localizedDescription)\n")
                completion(.failure(error))
                return
            }

            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil

            let remainingStdout = stdout.fileHandleForReading.readDataToEndOfFile()
            let remainingStderr = stderr.fileHandleForReading.readDataToEndOfFile()
            outputData.append(remainingStdout)
            errorData.append(remainingStderr)

            let responseText = String(data: outputData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let errorText = String(data: errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if process.terminationStatus == 0 {
                completion(.success(responseText))
            } else {
                let message = errorText.isEmpty ? responseText : errorText
                completion(.failure(RuntimeError.processFailed(message.isEmpty ? "Claude Code process failed." : message)))
            }
        }
    }

    private static func resolveExecutablePath() -> String? {
        let stored = (UserDefaults.standard.string(forKey: "claudeCodeExecutablePath") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !stored.isEmpty, FileManager.default.isExecutableFile(atPath: NSString(string: stored).expandingTildeInPath) {
            return NSString(string: stored).expandingTildeInPath
        }

        let candidates = [
            "\(NSHomeDirectory())/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "/usr/bin/claude",
        ]

        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }

        return nil
    }

    enum RuntimeError: LocalizedError {
        case unavailable
        case processFailed(String)

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return "Claude Code runtime is not available."
            case .processFailed(let message):
                return message
            }
        }
    }
}
