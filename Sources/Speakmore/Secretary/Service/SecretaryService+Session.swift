import Foundation

/// Session lifecycle management for the single-agent loop.
extension SecretaryService {

    /// Start a new agent session with a fresh per-session working directory.
    ///
    /// If a session is already active, this is a no-op.
    /// Call `endAgentSession()` first if you want to start a fresh session.
    func startAgentSession() {
        guard agentSession == nil else {
            print("[Secretary] Agent session already active, skipping start")
            return
        }

        let sessionDir = DataDirectory.newSecretarySessionDirectory()
        currentSessionDirectory = sessionDir

        let session = runtime.makeSession(
            systemPrompt: effectiveSystemPrompt,
            workingDirectory: sessionDir
        )
        session.backendSessionID = UUID().uuidString
        agentSession = session

        print("[Secretary] Started agent session in \(sessionDir)")
    }

    /// End the current agent session and clear session state.
    func endAgentSession() {
        if let dir = currentSessionDirectory {
            print("[Secretary] Ending agent session in \(dir)")
        }
        agentSession = nil
        currentSessionDirectory = nil
    }

    /// Execute a task within the current agent session.
    ///
    /// If no session is active, one will be started automatically.
    /// The task is sent as a message in the existing session rather than
    /// spawning a new detached process.
    func executeTaskInSession(_ ownerId: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == ownerId }),
              tasks[idx].status == .pending else { return }
        guard runtime.isAvailable else {
            tasks[idx].status = .failed
            tasks[idx].result = runtime.availabilityDescription
            return
        }

        // Ensure we have an active session
        if agentSession == nil {
            startAgentSession()
        }

        guard let session = agentSession else {
            tasks[idx].status = .failed
            tasks[idx].result = "Failed to create agent session."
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

        writeAgentRunRecordHeader(
            agentId: agentId,
            logURL: logURL,
            title: task.title,
            details: task.description,
            runtimeName: runtime.name,
            runtimeInfo: runtime.availabilityDescription
        )

        let prompt = "Execute this task: \(task.title)\n\nDetails: \(task.description)\n\nProvide the result directly."

        appendToAgentLog(
            agentId: agentId,
            url: logURL,
            text: "[session] Sending task as message in session \(session.backendSessionID ?? "unknown")\n[session] Working directory: \(session.workingDirectory)\n"
        )

        runtime.sendMessage(prompt, in: session) { [weak self] result in
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard let taskIdx = self.tasks.firstIndex(where: { $0.id == ownerId }) else { return }

                switch result {
                case .success(let response):
                    self.appendToAgentLog(
                        agentId: agentId,
                        url: logURL,
                        text: "\n[session] Task completed successfully\nResult: \(response)\n"
                    )
                    self.tasks[taskIdx].status = .done
                    self.tasks[taskIdx].result = response
                    self.updateAgentRunRecordStatus(agentId: agentId, status: .done)
                    print("[Secretary] Session task \(agentId) done")
                case .failure(let error):
                    self.appendToAgentLog(
                        agentId: agentId,
                        url: logURL,
                        text: "\n[session] Task failed\nERROR: \(error.localizedDescription)\n"
                    )
                    self.tasks[taskIdx].status = .failed
                    self.tasks[taskIdx].result = error.localizedDescription
                    self.updateAgentRunRecordStatus(agentId: agentId, status: .failed)
                    print("[Secretary] Session task \(agentId) failed")
                }
            }
        }
    }

    /// Execute all pending tasks within the current agent session.
    func executeAllPendingInSession() {
        for task in tasks where task.status == .pending {
            executeTaskInSession(task.id)
        }
    }
}
