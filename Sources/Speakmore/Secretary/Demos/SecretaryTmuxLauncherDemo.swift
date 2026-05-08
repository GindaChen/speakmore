import Foundation

/// Lower-level tmux shell demo kept for debugging and comparison.
extension SecretaryService {
    func runTmuxLauncherDemo() {
        guard let tmuxPath = resolveTmuxPath() else {
            planningOutput = "tmux is not installed or not on the expected path."
            return
        }

        let sessionName = "speakmore-debug-\(UUID().uuidString.prefix(8))"
        let agent = createAgentRunRecord(
            ownerId: "demo-tmux",
            title: "tmux launcher test",
            insertAtFront: true
        )
        let agentId = agent.id
        let logURL = agent.logURL

        do {
            let renderedScript = try writeTmuxDemoScript(
                templateName: "secretary-tmux-demo",
                replacements: [
                    "LOG": DetachedProcessLauncher.shellEscape(logURL.path),
                ],
                logURL: logURL
            )
            let sendCommand = "/bin/zsh \(DetachedProcessLauncher.shellEscape(renderedScript.url.path))"

            writeAgentRunRecordHeader(
                agentId: agentId,
                logURL: logURL,
                title: "tmux launcher test",
                details: "Runs a short zsh command inside tmux and appends to the same worker log.",
                runtimeName: tmuxPath,
                runtimeInfo: "Detached tmux probe for comparing shell/TTY behavior."
            )
            appendToAgentLog(agentId: agentId, url: logURL, text: """
            [runtime] tmux session: \(sessionName)
            [runtime] attach with: tmux attach -t \(sessionName)
            [runtime] tmux script: \(renderedScript.url.path)
            [runtime] send command:
            \(sendCommand)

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
            appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] failed to write tmux script\nERROR: \(error.localizedDescription)\n")
            updateAgentRunRecordStatus(agentId: agentId, status: .failed)
        }
    }
}
