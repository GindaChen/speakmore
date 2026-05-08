import Foundation

/// Claude-backed tmux demo entry point exposed from the secretary UI.
extension SecretaryService {
    func runTmuxClaudeDemo() {
        guard let tmuxPath = resolveTmuxPath() else {
            planningOutput = "tmux is not installed or not on the expected path."
            return
        }
        guard let claudeRuntime = runtime as? ClaudeCodeAgentRuntime else {
            planningOutput = "Current runtime is not Claude Code."
            return
        }

        let sessionName = "speakmore-claude-\(UUID().uuidString.prefix(8))"
        let agent = createAgentRunRecord(
            ownerId: "demo-tmux-claude",
            title: "tmux Claude test",
            insertAtFront: true
        )
        let agentId = agent.id
        let logURL = agent.logURL
        let claudeLogURL = DetachedProcessLauncher.defaultClaudeLogURL(for: logURL)
        let request = AgentRuntimeDetachedTaskRequest(
            systemPrompt: "You are a test assistant. Reply with exactly one short line.",
            prompt: "Say exactly: tmux claude demo ok",
            workingDirectory: workingDirectory,
            logURL: logURL,
            claudeLogURL: claudeLogURL
        )

        guard let templateContext = claudeRuntime.detachedTaskTemplateContext(for: request),
              let launchInfo = claudeRuntime.detachedTaskLaunchInfo(for: request) else {
            appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] failed to build Claude launch context\n")
            updateAgentRunRecordStatus(agentId: agentId, status: .failed)
            return
        }

        do {
            let renderedScript = try writeTmuxDemoScript(
                templateName: "secretary-tmux-claude-demo",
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

            writeAgentRunRecordHeader(
                agentId: agentId,
                logURL: logURL,
                title: "tmux Claude test",
                details: "Creates a tmux session, then sends one zsh script containing the normal detached Claude command.",
                runtimeName: tmuxPath,
                runtimeInfo: claudeRuntime.availabilityDescription
            )
            appendToAgentLog(agentId: agentId, url: logURL, text: """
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

            launchTmuxDemoSession(
                tmuxPath: tmuxPath,
                sessionName: sessionName,
                agentId: agentId,
                logURL: logURL,
                sendCommand: sendCommand
            )
        } catch {
            appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] failed to write tmux Claude script\nERROR: \(error.localizedDescription)\n")
            updateAgentRunRecordStatus(agentId: agentId, status: .failed)
        }
    }
}
