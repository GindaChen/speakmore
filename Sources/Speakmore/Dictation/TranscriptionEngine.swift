import Foundation
import AppKit
import Observation

/// The recording state machine.
enum RecordingState: String {
    case idle = "Ready"
    case connecting = "Connecting..."
    case recording = "Recording"
    case stopping = "Stopping..."
    case polishing = "Polishing..."
}

/// Dictation mode vs Agent mode vs Secretary mode.
enum InteractionMode: String {
    case dictation = "Dictation"
    case agent = "Agent"
    case secretary = "Secretary"
}

/// Coordinates audio capture → STT provider → (optional) polish → paste.
@Observable
final class TranscriptionEngine {
    var state: RecordingState = .idle
    var errorMessage: String?
    let store = TranscriptStore()
    var audioLevel: Float = 0.0
    var polishedText: String = ""
    private let agentRuntime: any AgentRuntime

    /// Current interaction mode: dictation, direct agent, or secretary.
    var interactionMode: InteractionMode = .dictation
    /// Agent service for agent mode
    let agentService: AgentService
    /// Secretary service for secretary mode
    let secretaryService: SecretaryService
    /// Auto‑paste enabled flag (Command+/ toggles)
    private(set) var autoPasteEnabled: Bool = false
    /// When true, dictation overlay stays visible after dictation stops
    var overlayPinned: Bool = false

    /// Toggle auto‑paste behavior
    func toggleAutoPaste() {
        autoPasteEnabled.toggle()
        print("[TranscriptionEngine] Auto‑paste → \(autoPasteEnabled)")
    }

    private let audioManager = AudioCaptureManager()
    private var sttService: STTProvider
    let templateManager = TemplateManager()
    private var apiKey: String = ""
    private var stopTimer: DispatchWorkItem?
    private var screenContext: String?
    /// Tracks how many committed segments have been sent to the agent already
    private var lastSentSegmentCount: Int = 0
    /// Tracks a locally forced commit so we can ignore the provider echo.
    private var pendingManualCommittedText: String?

    var isRecording: Bool { state == .recording }
    var isIdle: Bool { state == .idle }
    var isPolishing: Bool { state == .polishing }
    var isAgentMode: Bool { interactionMode == .agent }
    var isSecretaryMode: Bool { interactionMode == .secretary }

    /// Cycle through all interaction modes: dictation → agent → secretary
    func toggleMode() {
        switch interactionMode {
        case .dictation:
            interactionMode = .agent
        case .agent:
            interactionMode = .secretary
            secretaryService.isListening = true
            secretaryService.agentState = .listening
        case .secretary:
            interactionMode = .dictation
            secretaryService.isListening = false
            secretaryService.agentState = .idle
        }
        print("[TranscriptionEngine] Mode → \(interactionMode.rawValue)")
    }

    /// Cycle through the primary user-facing modes, currently skipping direct agent mode.
    func togglePrimaryMode() {
        switch interactionMode {
        case .dictation:
            interactionMode = .secretary
            secretaryService.isListening = true
            secretaryService.agentState = .listening
        case .secretary:
            interactionMode = .dictation
            secretaryService.isListening = false
            secretaryService.agentState = .idle
        case .agent:
            interactionMode = .secretary
            secretaryService.isListening = true
            secretaryService.agentState = .listening
        }
        print("[TranscriptionEngine] Primary mode → \(interactionMode.rawValue)")
    }

    init() {
        let runtime = AgentRuntimeFactory.makeDefault()
        self.agentRuntime = runtime
        self.agentService = AgentService(runtime: runtime)
        self.secretaryService = SecretaryService(runtime: runtime)
        sttService = Self.createProvider()
        setupCallbacks()
    }

    /// Recreate the STT provider from current settings.
    func refreshProvider() {
        sttService = Self.createProvider()
        setupCallbacks()
    }

    func recordError(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let existing = errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !existing.isEmpty else {
            errorMessage = trimmed
            return
        }

        if errorPriority(for: trimmed) >= errorPriority(for: existing) {
            errorMessage = trimmed
        }
    }

    private static func createProvider() -> STTProvider {
        let rawType = UserDefaults.standard.string(forKey: "sttProvider") ?? STTProviderType.elevenLabs.rawValue
        let providerType = STTProviderType(rawValue: rawType) ?? .elevenLabs

        switch providerType {
        case .elevenLabs:
            return ElevenLabsSTTService()
        case .openAICompatible:
            let svc = OpenAICompatibleSTTService()
            OpenAICompatibleSTTService.endpoint = UserDefaults.standard.string(forKey: "openaiEndpoint") ?? "https://api.openai.com/v1/audio/transcriptions"
            OpenAICompatibleSTTService.model = UserDefaults.standard.string(forKey: "openaiModel") ?? "whisper-1"
            return svc
        }
    }

    // MARK: - Public API

    func toggle(apiKey: String, language: String? = nil) {
        if isIdle {
            startRecording(apiKey: apiKey, language: language)
        } else if isRecording {
            stopRecording()
        }
    }

    func startRecording(apiKey: String, language: String? = nil) {
        guard state == .idle else { return }

        self.apiKey = apiKey
        errorMessage = nil
        store.reset()
        polishedText = ""
        screenContext = nil
        lastSentSegmentCount = 0
        pendingManualCommittedText = nil
        state = .connecting

        // Capture screen context if enabled (before recording starts)
        if PolishService.isEnabled && PolishService.contextAwarenessEnabled {
            Task {
                let ctx = await ScreenContextService.captureScreenContext()
                await MainActor.run { self.screenContext = ctx }
            }
        }

        sttService.connect(apiKey: apiKey, language: language)
    }

    func stopRecording() {
        guard state == .recording || state == .connecting else { return }
        state = .stopping

        // Lock in the current visible partial ("…" text) BEFORE we tear down the
        // STT connection — otherwise a slow server-side commit can drop the tail of
        // the user's utterance and we paste only the earlier committed segments.
        // pendingManualCommittedText is honored by onCommittedTranscript so a late
        // duplicate event won't re-append the same text.
        commitPendingTranscript()

        audioManager.stopCapture()
        audioLevel = 0
        sttService.sendCommit()

        let timeout = DispatchWorkItem { [weak self] in
            self?.finalize()
        }
        stopTimer = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: timeout)
    }

    /// Cancel the current recording without pasting or polishing.
    /// The audio files and any partial transcript are preserved in History.
    func cancelRecording() {
        guard state != .idle else { return }
        print("[TranscriptionEngine] Cancelled")
        stopTimer?.cancel()
        stopTimer = nil
        // Stop capture FIRST (sets lastRecordingPath), THEN save transcript, THEN reset store.
        audioManager.stopCapture()
        audioLevel = 0
        sttService.disconnect()
        savePartialSession(reason: "Cancelled")
        store.reset()
        polishedText = ""
        errorMessage = nil
        state = .idle
    }

    /// Commit any pending partial transcript so it's included in finalText.
    func commitPendingTranscript() {
        let partial = store.partialText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !partial.isEmpty {
            store.appendCommitted(partial)
            pendingManualCommittedText = partial
        }
    }

    func shouldIgnoreCommittedTranscriptEcho(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == pendingManualCommittedText else {
            return false
        }
        pendingManualCommittedText = nil
        return true
    }

    /// Send only the newest committed segment to the agent as a new user turn.
    /// This creates proper multi-turn conversation instead of resending the full text.
    func sendCommittedSegmentToAgent() {
        guard interactionMode == .agent, state == .recording || state == .stopping else { return }

        let segments = store.committedSegments
        guard segments.count > lastSentSegmentCount else { return }

        // Get only the new segments that haven't been sent yet
        let newSegments = segments[lastSentSegmentCount...]
        let newText = newSegments.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newText.isEmpty else { return }

        lastSentSegmentCount = segments.count

        print("[TranscriptionEngine] Sending segment to agent: \(newText.prefix(80))…")
        agentService.send(
            transcript: newText,
            onChunk: { _ in },
            completion: { [weak self] result in
                switch result {
                case .success(let response):
                    // Auto-copy agent response to clipboard
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(response, forType: .string)
                    print("[TranscriptionEngine] Agent response copied to clipboard")
                case .failure(let err):
                    self?.errorMessage = "Agent: \(err.localizedDescription)"
                }
            }
        )
    }

    /// Called when committed_transcript arrives while stopping, or timeout fires.
    private func finalize() {
        guard state == .stopping else { return }

        stopTimer?.cancel()
        stopTimer = nil
        sttService.disconnect()

        // Ensure any remaining partial transcript is committed
        commitPendingTranscript()

        // lastRecordingPath is now the session folder
        let sessionDir = audioManager.lastRecordingPath
        let rawText = store.finalText

        // Save transcript
        if let dir = sessionDir, !rawText.isEmpty {
            let txtPath = "\(dir)/transcript.txt"
            try? rawText.write(toFile: txtPath, atomically: true, encoding: .utf8)
            print("[TranscriptionEngine] Transcript → \(txtPath)")
        }

        // Route based on interaction mode
        if interactionMode == .agent {
            // Agent mode — send any remaining unsent segments
            sendCommittedSegmentToAgent()
            state = .idle
        } else if PolishService.isEnabled, let template = templateManager.selected, !rawText.isEmpty {
            // Polish mode — existing behavior
            state = .polishing
            print("[TranscriptionEngine] Polishing with template: \(template.name)")

            let logPath = sessionDir.map { "\($0)/llm-log.txt" }

            PolishService.polish(
                transcript: rawText,
                template: template,
                screenContext: screenContext,
                logPath: logPath,
                onChunk: { [weak self] chunk in
                    self?.polishedText = chunk
                },
                completion: { [weak self] result in
                    guard let self = self else { return }

                    switch result {
                    case .success(let polished):
                        print("[TranscriptionEngine] Polished: \(polished.prefix(100))...")
                        if let dir = sessionDir {
                            let polishedPath = "\(dir)/polished.txt"
                            try? polished.write(toFile: polishedPath, atomically: true, encoding: .utf8)
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            PasteService.paste(polished)
                        }
                    case .failure(let err):
                        self.errorMessage = "Polish: \(err.localizedDescription)"
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            PasteService.paste(rawText)
                        }
                    }

                    self.state = .idle
                }
            )
        } else {
            // No polish — paste raw transcript directly
            if !rawText.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    PasteService.paste(rawText)
                }
            }
            state = .idle
        }

        print("[TranscriptionEngine] Finalized (text: \(store.finalText.prefix(80))...)")
    }

    // MARK: - Private Setup

    private func setupCallbacks() {
        sttService.onSessionStarted = { [weak self] in
            guard let self = self else { return }
            self.state = .recording

            do {
                self.audioManager.onAudioChunk = { [weak self] base64Audio in
                    self?.sttService.sendAudioChunk(base64Audio)
                }
                self.audioManager.onAudioLevel = { [weak self] level in
                    DispatchQueue.main.async {
                        self?.audioLevel = level
                    }
                }
                try self.audioManager.startCapture()
            } catch {
                self.recordError(error.localizedDescription)
                self.stopRecording()
            }
        }

        sttService.onPartialTranscript = { [weak self] text in
            if !text.isEmpty { sttVerboseLog("[Partial] \(text)") }
            self?.store.updatePartial(text)
            self?.secretaryService.feedTranscript(text, isPartial: true)
            // Don't send partials to agent — wait for committed segments
        }

        sttService.onCommittedTranscript = { [weak self] text in
            guard let self = self else { return }
            sttVerboseLog("[Committed] \(text)")
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

            if self.shouldIgnoreCommittedTranscriptEcho(trimmed) {
                sttVerboseLog("[TranscriptionEngine] Ignoring duplicate committed transcript after manual commit")
            } else {
                self.pendingManualCommittedText = nil
                self.store.appendCommitted(trimmed)
            }

            // Feed to secretary if in secretary mode
            self.secretaryService.feedTranscript(trimmed)

            // Send committed segment to agent as a new conversation turn
            self.sendCommittedSegmentToAgent()

            if self.state == .stopping {
                self.finalize()
            }
        }

        sttService.onError = { [weak self] message in
            self?.recordError(message)
            print("[TranscriptionEngine] Error: \(message)")
        }

        sttService.onDisconnected = { [weak self] in
            guard let self = self else { return }
            if self.state == .recording || self.state == .connecting {
                self.savePartialSession(reason: "Disconnected")
                self.audioManager.stopCapture()
                self.state = .idle
                if self.errorMessage == nil {
                    self.recordError("Connection lost")
                }
            }
        }
    }

    private func errorPriority(for message: String) -> Int {
        let lower = message.lowercased()

        if lower.contains("quota_exceeded")
            || lower.contains("auth_error")
            || lower.contains("api key")
            || lower.contains("permission")
        {
            return 3
        }

        if lower.contains("socket is not connected")
            || lower.contains("connection lost")
            || lower.contains("cancelled")
        {
            return 1
        }

        return 2
    }

    // MARK: - Session Persistence

    /// Save whatever transcript exists to the session folder so the entry always appears in History.
    /// Called on cancel and unexpected disconnect to preserve the raw audio for recovery.
    private func savePartialSession(reason: String) {
        let text = store.fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let transcript = text.isEmpty ? "[\(reason) — no transcript]" : text
        if let dir = audioManager.lastRecordingPath {
            let txtPath = "\(dir)/transcript.txt"
            // Don't overwrite if finalize() already wrote a proper transcript
            if !FileManager.default.fileExists(atPath: txtPath) {
                try? transcript.write(toFile: txtPath, atomically: true, encoding: .utf8)
                print("[TranscriptionEngine] Saved partial session (\(reason)) → \(txtPath)")
            }
        }
    }
}
