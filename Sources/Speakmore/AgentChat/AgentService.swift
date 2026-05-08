import Foundation
import Observation

/// Coordinates direct agent chat on top of a shared runtime backend.
@Observable
final class AgentService {
    private let runtime: any AgentRuntime
    private let workingDirectory: String

    /// Agent response text (streaming)
    var responseText: String = ""
    /// Whether a request is in-flight
    var isProcessing: Bool = false
    /// Persona manager — loads/saves from personas.json
    let personaManager = PersonaManager()
    /// The currently active persona
    var persona: AgentPersona = .tom
    private var runtimeSession: AgentRuntimeSession

    /// Conversation history for multi-turn
    private(set) var messages: [[String: String]] = []

    /// The last transcript we sent — used to diff/detect new content
    private(set) var lastSentTranscript: String = ""

    /// Stores the full messages payload of the most recent request (system + history + user)
    private(set) var lastSentMessages: [[String: String]] = []

    /// Session persistence
    let sessionManager = AgentSessionManager()
    private(set) var currentSessionId: String?

    var runtimeName: String { runtime.name }
    var runtimeAvailability: String { runtime.availabilityDescription }
    var runtimeSessionIdentifier: String? { runtimeSession.backendSessionID }

    init(
        runtime: any AgentRuntime = AgentRuntimeFactory.makeDefault(),
        workingDirectory: String = AgentRuntimeFactory.defaultWorkingDirectory()
    ) {
        self.runtime = runtime
        self.workingDirectory = workingDirectory
        self.runtimeSession = runtime.makeSession(
            systemPrompt: AgentPersona.tom.systemPrompt,
            workingDirectory: workingDirectory
        )
    }

    /// Returns a readable representation of the last prompt sent to the LLM
    func getLastPrompt() -> String {
        var prompt = ""
        for msg in lastSentMessages {
            if let role = msg["role"], let content = msg["content"] {
                prompt += "[\(role)]: \(content)\n"
            }
        }
        return prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Persona Management

    /// Switch to a different persona and reset the conversation.
    func switchPersona(_ newPersona: AgentPersona) {
        guard newPersona.id != persona.id else { return }
        persona = newPersona
        reset()
        print("[AgentService] Switched to persona: \(persona.name)")
    }

    // MARK: - Public API

    /// Send the current transcript to the agent. Manages conversation history internally.
    func send(transcript: String,
              onChunk: @escaping (String) -> Void,
              completion: @escaping (Result<String, Error>) -> Void) {
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        // Don't re-send identical text
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != lastSentTranscript else { return }
        lastSentTranscript = trimmed

        isProcessing = true

        runtimeSession.systemPrompt = persona.systemPrompt
        lastSentMessages = [
            ["role": "system", "content": persona.systemPrompt]
        ] + messages + [
            ["role": "user", "content": trimmed]
        ]

        print("[AgentService] Sending via \(runtime.name)")
        print("[AgentService] User: \(trimmed.prefix(200))")

        runtime.sendMessage(trimmed, in: runtimeSession) { [weak self] result in
            guard let self = self else { return }

            DispatchQueue.main.async {
                self.isProcessing = false
            }

            switch result {
            case .success(let agentResponse):
                print("[AgentService] Response: \(agentResponse.prefix(200))")
                DispatchQueue.main.async {
                    self.syncMessagesFromRuntimeSession()
                    self.responseText = agentResponse
                    onChunk(agentResponse)
                    completion(.success(agentResponse))
                    self.saveCurrentSession()
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    completion(.failure(error))
                }
            }
        }
    }

    private func syncMessagesFromRuntimeSession() {
        messages = runtimeSession.history.map {
            ["role": $0.role.rawValue, "content": $0.content]
        }
    }

    private func rebuildRuntimeSessionFromMessages() {
        runtimeSession = runtime.makeSession(
            systemPrompt: persona.systemPrompt,
            workingDirectory: workingDirectory
        )
        runtimeSession.history = messages.compactMap { message in
            guard let roleRaw = message["role"],
                  let role = AgentRuntimeMessage.Role(rawValue: roleRaw),
                  let content = message["content"] else {
                return nil
            }
            return AgentRuntimeMessage(role: role, content: content)
        }
    }

    private func clearConversationState() {
        messages = []
        responseText = ""
        isProcessing = false
        lastSentTranscript = ""
        currentSessionId = nil
        runtimeSession = runtime.makeSession(
            systemPrompt: persona.systemPrompt,
            workingDirectory: workingDirectory
        )
    }

    /// Reset the conversation (saves current session first)
    func reset() {
        saveCurrentSession()
        clearConversationState()
    }

    /// Save the current conversation to disk.
    func saveCurrentSession() {
        guard !messages.isEmpty else { return }
        if let id = currentSessionId {
            sessionManager.update(id, messages: messages)
        } else {
            currentSessionId = sessionManager.save(
                messages: messages,
                personaName: persona.name,
                personaEmoji: persona.emoji
            )
        }
    }

    /// Load a past session back into the conversation.
    func loadSession(_ session: AgentSession) {
        saveCurrentSession()
        messages = session.messages
        currentSessionId = session.id
        responseText = messages.last(where: { $0["role"] == "assistant" })?["content"] ?? ""
        lastSentTranscript = messages.last(where: { $0["role"] == "user" })?["content"] ?? ""
        rebuildRuntimeSessionFromMessages()
        print("[AgentService] Loaded session \(session.id) (\(session.turnCount) turns)")
    }

    // MARK: - Errors

    enum AgentError: LocalizedError {
        case invalidEndpoint
        case serializationError
        case noResponse
        case httpError(String)

        var errorDescription: String? {
            switch self {
            case .invalidEndpoint: return "Invalid agent endpoint URL"
            case .serializationError: return "Failed to serialize agent request"
            case .noResponse: return "No response from agent"
            case .httpError(let msg): return "Agent error: \(msg)"
            }
        }
    }
}
