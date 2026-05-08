import Foundation

/// Detached execution, log writing, and agent run bookkeeping.
extension SecretaryService {
    func executeTask(_ ownerId: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == ownerId }),
              tasks[idx].status == .pending else { return }
        guard runtime.isAvailable else {
            tasks[idx].status = .failed
            tasks[idx].result = runtime.availabilityDescription
            return
        }

        tasks[idx].status = .running
        let task = tasks[idx]
        let agent = createAgentRunRecord(
            ownerId: ownerId,
            title: task.title,
            insertAtFront: false
        )
        let agentId = agent.id
        let logURL = agent.logURL

        print("[Secretary] Spawning background agent \(agentId) for task \(ownerId)")

        writeAgentRunRecordHeader(
            agentId: agentId,
            logURL: logURL,
            title: task.title,
            details: task.description,
            runtimeName: runtime.name,
            runtimeInfo: runtime.availabilityDescription
        )

        let execSystem = "You are a helpful assistant. Execute the given task and provide the result. Be concise and direct. When you have a complete answer, provide it."
        let initialPrompt = "Execute this task: \(task.title)\n\nDetails: \(task.description)\n\nProvide the result directly."
        let claudeLogURL = DetachedProcessLauncher.defaultClaudeLogURL(for: logURL)
        let request = AgentRuntimeDetachedTaskRequest(
            systemPrompt: execSystem,
            prompt: initialPrompt,
            workingDirectory: workingDirectory,
            logURL: logURL,
            claudeLogURL: claudeLogURL
        )

        writeRuntimeInvocation(
            agentId: agentId,
            logURL: logURL,
            request: request,
            systemPrompt: execSystem,
            userPrompt: initialPrompt
        )

        if let claudeRuntime = runtime as? ClaudeCodeAgentRuntime,
           let tmuxPath = resolveTmuxPath() {
            executeTaskViaTmuxClaude(
                ownerId: ownerId,
                task: task,
                agentId: agentId,
                logURL: logURL,
                claudeLogURL: claudeLogURL,
                request: request,
                claudeRuntime: claudeRuntime,
                tmuxPath: tmuxPath
            )
            return
        }

        runtime.runDetachedTask(request) { [weak self] result in
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard let taskIdx = self.tasks.firstIndex(where: { $0.id == ownerId }) else { return }

                switch result {
                case .success(let response):
                    self.appendToAgentLog(
                        agentId: agentId,
                        url: logURL,
                        text: "\n[runtime] Worker completed successfully\n"
                    )
                    self.tasks[taskIdx].status = .done
                    self.tasks[taskIdx].result = response
                    self.updateAgentRunRecordStatus(agentId: agentId, status: .done)
                    print("[Secretary] Agent \(agentId) done")
                case .failure(let error):
                    self.appendToAgentLog(
                        agentId: agentId,
                        url: logURL,
                        text: "\n[runtime] Worker failed\nERROR: \(error.localizedDescription)\n"
                    )
                    self.tasks[taskIdx].status = .failed
                    self.tasks[taskIdx].result = error.localizedDescription
                    self.updateAgentRunRecordStatus(agentId: agentId, status: .failed)
                    print("[Secretary] Agent \(agentId) failed")
                }
            }
        }
    }

    func executeTaskViaTmuxClaude(
        ownerId: String,
        task: SecretaryTask,
        agentId: String,
        logURL: URL,
        claudeLogURL: URL,
        request: AgentRuntimeDetachedTaskRequest,
        claudeRuntime: ClaudeCodeAgentRuntime,
        tmuxPath: String
    ) {
        let sessionName = "speakmore-task-\(agentId.prefix(8))"

        guard let templateContext = claudeRuntime.detachedTaskTemplateContext(for: request),
              let launchInfo = claudeRuntime.detachedTaskLaunchInfo(for: request) else {
            appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] failed to build Claude launch context\n")
            if let taskIdx = tasks.firstIndex(where: { $0.id == ownerId }) {
                tasks[taskIdx].status = .failed
                tasks[taskIdx].result = "Failed to build Claude launch context."
            }
            updateAgentRunRecordStatus(agentId: agentId, status: .failed)
            return
        }

        do {
            let renderedScript = try writeTmuxTaskScript(
                templateName: "secretary-task-tmux-claude",
                replacements: [
                    "EXECUTABLE": DetachedProcessLauncher.shellEscape(templateContext.executablePath),
                    "WORKDIR": DetachedProcessLauncher.shellEscape(templateContext.workingDirectory),
                    "SYSTEM_PROMPT": DetachedProcessLauncher.shellEscape(templateContext.systemPrompt),
                    "MODEL": DetachedProcessLauncher.shellEscape(templateContext.model),
                    "PROMPT": DetachedProcessLauncher.shellEscape(templateContext.prompt),
                    "LOG": DetachedProcessLauncher.shellEscape(logURL.path),
                    "CLAUDE_LOG": DetachedProcessLauncher.shellEscape(claudeLogURL.path),
                ],
                logURL: logURL
            )
            let sendCommand = "/bin/zsh \(DetachedProcessLauncher.shellEscape(renderedScript.url.path))"
            let claudeCommand = DetachedProcessLauncher.wrappedCommand(
                executablePath: launchInfo.executablePath,
                arguments: launchInfo.arguments
            )

            appendToAgentLog(agentId: agentId, url: logURL, text: """
            [runtime] launch mode: tmux
            [runtime] tmux session: \(sessionName)
            [runtime] attach with: tmux attach -t \(sessionName)
            [runtime] tmux script: \(renderedScript.url.path)
            [runtime] Claude JSONL log: \(claudeLogURL.path)
            [runtime] send command:
            \(sendCommand)

            [runtime] Claude command:
            \(claudeCommand)

            [runtime] tmux script contents:
            \(renderedScript.text)

            """)

            launchTmuxTaskSession(
                tmuxPath: tmuxPath,
                sessionName: sessionName,
                agentId: agentId,
                logURL: logURL,
                ownerId: ownerId,
                sendCommand: sendCommand
            )
        } catch {
            appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] failed to write tmux task script\nERROR: \(error.localizedDescription)\n")
            if let taskIdx = tasks.firstIndex(where: { $0.id == ownerId }) {
                tasks[taskIdx].status = .failed
                tasks[taskIdx].result = error.localizedDescription
            }
            updateAgentRunRecordStatus(agentId: agentId, status: .failed)
        }
    }

    func executeAllPending() {
        for task in tasks where task.status == .pending {
            executeTask(task.id)
        }
    }

    func resolveTmuxPath() -> String? {
        let candidates = [
            "/opt/homebrew/bin/tmux",
            "/usr/local/bin/tmux",
            "/usr/bin/tmux",
            "\(NSHomeDirectory())/.local/bin/tmux"
        ]

        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return nil
    }

    func runControlProcess(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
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

            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                completion(.failure(error))
                return
            }

            let outputData = stdout.fileHandleForReading.readDataToEndOfFile()
            let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
            let outputText = String(data: outputData + errorData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if process.terminationStatus == 0 {
                completion(.success(outputText))
            } else {
                completion(.failure(NSError(
                    domain: "Speakmore.SecretaryService.ControlProcess",
                    code: Int(process.terminationStatus),
                    userInfo: [
                        NSLocalizedDescriptionKey: outputText.isEmpty
                            ? "Control process failed."
                            : outputText
                    ]
                )))
            }
        }
    }

    func createAgentRunRecord(
        ownerId: String,
        title: String,
        insertAtFront: Bool
    ) -> AgentRunRecord {
        let agentId = UUID().uuidString
        let logURL = agentsLogDir.appendingPathComponent("\(agentId).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let agent = AgentRunRecord(
            id: agentId,
            ownerId: ownerId,
            title: title,
            status: .running,
            logURL: logURL,
            startedAt: Date(),
            logText: "",
            lastLines: []
        )
        if insertAtFront {
            agentRuns.insert(agent, at: 0)
        } else {
            agentRuns.append(agent)
        }
        return agent
    }

    func writeAgentRunRecordHeader(
        agentId: String,
        logURL: URL,
        title: String,
        details: String,
        runtimeName: String,
        runtimeInfo: String
    ) {
        let header = """
        === Background Agent \(agentId) ===
        Runtime: \(runtimeName)
        Runtime info: \(runtimeInfo)
        Task: \(title)
        Details: \(details)
        Working directory: \(workingDirectory)
        Started: \(Date())

        """
        appendToAgentLog(agentId: agentId, url: logURL, text: header)
    }

    func writeRuntimeInvocation(
        agentId: String,
        logURL: URL,
        request: AgentRuntimeDetachedTaskRequest,
        systemPrompt: String,
        userPrompt: String
    ) {
        if let invocation = runtime.debugDetachedTaskInvocation(request) {
            appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] Command:\n\(invocation)\n\n")
        }
        appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] System prompt:\n\(systemPrompt)\n\n")
        appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] User prompt:\n\(userPrompt)\n\n")
        appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] Launching detached worker\n")
    }

    func updateAgentRunRecordStatus(agentId: String, status: SecretaryTask.TaskStatus) {
        guard let agentIndex = agentRuns.firstIndex(where: { $0.id == agentId }) else { return }
        agentRuns[agentIndex].status = status
    }

    func writeTmuxTaskScript(
        templateName: String,
        replacements: [String: String],
        logURL: URL
    ) throws -> (url: URL, text: String) {
        let scriptURL = logURL.deletingPathExtension().appendingPathExtension("tmux.zsh")
        let script = try ShellScriptTemplate.writeExecutableScript(
            named: templateName,
            fileExtension: "zsh.template",
            replacements: replacements,
            to: scriptURL
        )
        return (scriptURL, script)
    }

    func launchTmuxTaskSession(
        tmuxPath: String,
        sessionName: String,
        agentId: String,
        logURL: URL,
        ownerId: String,
        sendCommand: String
    ) {
        runControlProcess(
            executablePath: tmuxPath,
            arguments: ["new-session", "-d", "-s", sessionName, "/bin/zsh", "-i"],
            workingDirectory: workingDirectory
        ) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let output):
                DispatchQueue.main.async {
                    self.appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] tmux session created successfully\n")
                    if !output.isEmpty {
                        self.appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] tmux create output:\n\(output)\n")
                    }
                }

                self.runControlProcess(
                    executablePath: tmuxPath,
                    arguments: ["send-keys", "-t", sessionName, sendCommand, "C-m"],
                    workingDirectory: self.workingDirectory
                ) { [weak self] sendResult in
                    guard let self else { return }
                    DispatchQueue.main.async {
                        switch sendResult {
                        case .success(let sendOutput):
                            self.appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] tmux send-keys succeeded\n")
                            if !sendOutput.isEmpty {
                                self.appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] tmux send-keys output:\n\(sendOutput)\n")
                            }
                            self.startAgentRunMonitor()
                        case .failure(let error):
                            self.appendToAgentLog(agentId: agentId, url: logURL, text: "\n[runtime] tmux send-keys failed\nERROR: \(error.localizedDescription)\n")
                            if let taskIdx = self.tasks.firstIndex(where: { $0.id == ownerId }) {
                                self.tasks[taskIdx].status = .failed
                                self.tasks[taskIdx].result = error.localizedDescription
                            }
                            self.updateAgentRunRecordStatus(agentId: agentId, status: .failed)
                        }
                    }
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    self.appendToAgentLog(agentId: agentId, url: logURL, text: "\n[runtime] tmux session creation failed\nERROR: \(error.localizedDescription)\n")
                    if let taskIdx = self.tasks.firstIndex(where: { $0.id == ownerId }) {
                        self.tasks[taskIdx].status = .failed
                        self.tasks[taskIdx].result = error.localizedDescription
                    }
                    self.updateAgentRunRecordStatus(agentId: agentId, status: .failed)
                }
            }
        }
    }

    func startAgentRunMonitor() {
        agentRunMonitorWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshRunningAgentRuns()
        }
        agentRunMonitorWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func refreshRunningAgentRuns() {
        var hasRunningAgents = false

        for agent in agentRuns where agent.status == .running {
            let logText = (try? String(contentsOf: agent.logURL, encoding: .utf8)) ?? ""
            updateAgentRunRecordLogText(agentId: agent.id, text: logText)

            guard let exitCode = parseExitCode(from: logText) else {
                hasRunningAgents = true
                continue
            }

            let claudeLogURL = DetachedProcessLauncher.defaultClaudeLogURL(for: agent.logURL)
            let claudeLogText = (try? String(contentsOf: claudeLogURL, encoding: .utf8)) ?? ""
            let parsedResult = ClaudeCodeAgentRuntime.parseDetachedTaskResult(from: claudeLogText)

            if let taskIdx = tasks.firstIndex(where: { $0.id == agent.ownerId }),
               tasks[taskIdx].status == .running {
                if exitCode == 0 {
                    tasks[taskIdx].status = .done
                    tasks[taskIdx].result = parsedResult?.result ?? claudeLogText.trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    tasks[taskIdx].status = .failed
                    tasks[taskIdx].result = parsedResult?.result
                        ?? "tmux worker failed with exit code \(exitCode)"
                }
            }

            updateAgentRunRecordStatus(agentId: agent.id, status: exitCode == 0 ? .done : .failed)
        }

        if hasRunningAgents {
            startAgentRunMonitor()
        } else {
            agentRunMonitorWorkItem = nil
        }
    }

    func updateAgentRunRecordLogText(agentId: String, text: String) {
        guard let index = agentRuns.firstIndex(where: { $0.id == agentId }) else { return }
        agentRuns[index].logText = text
        let lines = text
            .components(separatedBy: "\n")
            .filter { !$0.isEmpty }
        agentRuns[index].lastLines = Array(lines.suffix(5))
    }

    func parseExitCode(from logText: String) -> Int? {
        let pattern = #"exit_code:\s*(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsrange = NSRange(logText.startIndex..<logText.endIndex, in: logText)
        let matches = regex.matches(in: logText, range: nsrange)
        guard let match = matches.last,
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: logText) else {
            return nil
        }
        return Int(logText[range])
    }

    func appendToAgentLog(agentId: String, url: URL, text: String) {
        DispatchQueue.main.async {
            guard let index = self.agentRuns.firstIndex(where: { $0.id == agentId }) else { return }
            self.agentRuns[index].logText += text
            let lines = self.agentRuns[index].logText
                .components(separatedBy: "\n")
                .filter { !$0.isEmpty }
            self.agentRuns[index].lastLines = Array(lines.suffix(5))
        }

        backgroundLogWriteQueue.async {
            guard let handle = try? FileHandle(forWritingTo: url) else {
                try? text.write(to: url, atomically: false, encoding: .utf8)
                return
            }
            handle.seekToEndOfFile()
            if let data = text.data(using: .utf8) {
                handle.write(data)
            }
            try? handle.close()
        }
    }
}
