import Foundation

/// Cleanup and reset helpers for secretary state.
extension SecretaryService {
    func addTask(title: String, description: String = "") {
        let task = SecretaryTask(
            id: UUID().uuidString,
            title: title,
            description: description,
            status: .pending,
            result: nil,
            createdAt: Date()
        )
        tasks.append(task)
    }

    func toggleTaskStatus(_ taskId: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        switch tasks[idx].status {
        case .pending: tasks[idx].status = .done
        case .done:    tasks[idx].status = .pending
        default:       break  // don't toggle running/failed
        }
    }

    func deleteTask(_ taskId: String) {
        tasks.removeAll { $0.id == taskId }
    }

    func updateTaskTitle(_ taskId: String, newTitle: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        tasks[idx].title = newTitle
    }

    func moveTask(from source: IndexSet, to destination: Int) {
        tasks.move(fromOffsets: source, toOffset: destination)
    }

    func clearTasks() {
        agentRunMonitorWorkItem?.cancel()
        agentRunMonitorWorkItem = nil
        tasks.removeAll()
        agentRuns.removeAll()
    }

    func clearBuffer() {
        transcriptBuffer.removeAll()
        liveDraftText = ""
        pendingManualCommittedText = nil
        lastAddressedText = ""
        lastUnderstanding = ""
        lastPlannedContextFingerprint = ""
        hasPendingAddressedContinuation = false
        pendingAddressedContinuationDeadline = nil
        pendingIntentReplayText = nil
    }

    func reset() {
        agentRunMonitorWorkItem?.cancel()
        agentRunMonitorWorkItem = nil
        tasks.removeAll()
        agentRuns.removeAll()
        transcriptBuffer.removeAll()
        liveDraftText = ""
        pendingManualCommittedText = nil
        lastAddressedText = ""
        lastUnderstanding = ""
        lastPlannedContextFingerprint = ""
        planningOutput = ""
        hasPendingAddressedContinuation = false
        pendingAddressedContinuationDeadline = nil
        pendingIntentReplayText = nil
        lastIntentDecision = SecretaryIntentDecision(
            addressed: false,
            readyToAct: false,
            confidence: 0,
            reason: "Waiting for transcript"
        )
        agentState = isListening ? .listening : .idle
    }
}
