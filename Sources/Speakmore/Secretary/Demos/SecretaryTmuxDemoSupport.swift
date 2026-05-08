import Foundation

/// Shared tmux demo helpers for script rendering and detached session startup.
extension SecretaryService {
    @discardableResult
    func writeTmuxDemoScript(
        templateName: String,
        replacements: [String: String],
        logURL: URL
    ) throws -> (url: URL, text: String) {
        let scriptURL = logURL.deletingPathExtension().appendingPathExtension("tmux.zsh")
        let script = try ShellScriptTemplate.writeExecutableScript(
            named: templateName,
            fileExtension: "zsh.template",
            subdirectory: "Demos",
            replacements: replacements,
            to: scriptURL
        )
        return (scriptURL, script)
    }

    func launchTmuxDemoSession(
        tmuxPath: String,
        sessionName: String,
        agentId: String,
        logURL: URL,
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
                    DispatchQueue.main.async {
                        guard let self else { return }
                        switch sendResult {
                        case .success(let sendOutput):
                            self.appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] tmux send-keys succeeded\n")
                            if !sendOutput.isEmpty {
                                self.appendToAgentLog(agentId: agentId, url: logURL, text: "[runtime] tmux send-keys output:\n\(sendOutput)\n")
                            }
                            self.updateAgentRunRecordStatus(agentId: agentId, status: .done)
                        case .failure(let error):
                            self.appendToAgentLog(agentId: agentId, url: logURL, text: "\n[runtime] tmux send-keys failed\nERROR: \(error.localizedDescription)\n")
                            self.updateAgentRunRecordStatus(agentId: agentId, status: .failed)
                        }
                    }
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    self.appendToAgentLog(agentId: agentId, url: logURL, text: "\n[runtime] tmux session creation failed\nERROR: \(error.localizedDescription)\n")
                    self.updateAgentRunRecordStatus(agentId: agentId, status: .failed)
                }
            }
        }
    }
}
