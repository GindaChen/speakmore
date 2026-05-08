import Foundation

/// Transcript ingestion and session snapshot helpers for secretary mode.
extension SecretaryService {
    var hasBufferedContext: Bool {
        !currentSessionSnapshot().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var awaitingExplicitCommit: Bool {
        triggerMode == .explicitCommit && hasBufferedContext && agentState != .planning
    }

    func feedTranscript(_ text: String, isPartial: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if !isPartial && shouldIgnoreManualCommitEcho(trimmed) {
            print("[Secretary] Ignoring duplicate committed transcript after explicit commit")
            return
        }

        if isPartial {
            liveDraftText = trimmed
        } else {
            transcriptBuffer.append(trimmed)
            liveDraftText = ""
            print("[Secretary] Buffer append: \"\(trimmed.prefix(80))\" (buffer=\(transcriptBuffer.count) segments)")
        }

        guard isListening, agentState != .planning else {
            if isListening && agentState == .planning && triggerMode == .automatic {
                pendingIntentReplayText = trimmed
                print("[Secretary] Queued intent replay after planning for: \"\(trimmed.prefix(60))\"")
            }
            print("[Secretary] feedTranscript skip — isListening=\(isListening) state=\(agentState.rawValue)")
            return
        }

        if triggerMode == .explicitCommit {
            agentState = .listening
            print("[Secretary] Explicit commit mode — buffering transcript only")
            return
        }

        intentDebounce?.cancel()
        print("[Secretary] Intent debounce scheduled for: \"\(trimmed.prefix(60))\"")
        let work = DispatchWorkItem { [weak self] in
            self?.checkIntent(triggerText: trimmed)
        }
        intentDebounce = work
        DispatchQueue.global(qos: .utility)
            .asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func currentPlanningContext() -> String {
        currentSessionSnapshot()
    }

    func currentIntentContext() -> String {
        currentSessionSnapshot()
    }

    @discardableResult
    func commitPendingDraft() -> Bool {
        let draft = liveDraftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty else { return false }

        transcriptBuffer.append(draft)
        liveDraftText = ""
        pendingManualCommittedText = draft
        print("[Secretary] Draft committed for explicit execution: \"\(draft.prefix(80))\"")
        return true
    }

    func requestExecutionCommit() {
        guard isListening else {
            planningOutput = "Secretary is not listening yet."
            print("[Secretary] Explicit commit ignored — not listening")
            return
        }
        guard agentState != .planning else {
            print("[Secretary] Explicit commit ignored — planning already in progress")
            return
        }

        commitPendingDraft()
        let context = currentPlanningContext().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !context.isEmpty else {
            planningOutput = "Nothing captured yet."
            agentState = .listening
            print("[Secretary] Explicit commit ignored — no buffered context")
            return
        }

        lastIntentDecision = SecretaryIntentDecision(
            addressed: true,
            readyToAct: true,
            confidence: 1,
            reason: "explicit commit"
        )
        hasPendingAddressedContinuation = false
        pendingAddressedContinuationDeadline = nil
        pendingIntentReplayText = nil
        print("[Secretary] Explicit commit accepted — planning current context")
        triggerPlanning(force: true)
    }

    func shouldIgnoreManualCommitEcho(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == pendingManualCommittedText else {
            return false
        }
        pendingManualCommittedText = nil
        return true
    }

    private func currentSessionSnapshot() -> String {
        let committed = transcriptBuffer.joined(separator: " ")
        let draft = liveDraftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.isEmpty { return committed }
        return committed.isEmpty ? draft : committed + " " + draft
    }
}
