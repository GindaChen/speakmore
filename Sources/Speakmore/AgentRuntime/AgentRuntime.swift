import Foundation

struct AgentRuntimeMessage: Codable, Equatable {
    enum Role: String, Codable {
        case user
        case assistant
    }

    var role: Role
    var content: String
}

final class AgentRuntimeSession {
    let id: UUID
    var systemPrompt: String
    let workingDirectory: String
    var history: [AgentRuntimeMessage]
    var backendSessionID: String?

    init(
        id: UUID = UUID(),
        systemPrompt: String,
        workingDirectory: String,
        history: [AgentRuntimeMessage] = [],
        backendSessionID: String? = nil
    ) {
        self.id = id
        self.systemPrompt = systemPrompt
        self.workingDirectory = workingDirectory
        self.history = history
        self.backendSessionID = backendSessionID
    }
}

struct AgentRuntimeDetachedTaskRequest {
    let systemPrompt: String
    let prompt: String
    let workingDirectory: String
    let logURL: URL
    let claudeLogURL: URL?

    init(
        systemPrompt: String,
        prompt: String,
        workingDirectory: String,
        logURL: URL,
        claudeLogURL: URL? = nil
    ) {
        self.systemPrompt = systemPrompt
        self.prompt = prompt
        self.workingDirectory = workingDirectory
        self.logURL = logURL
        self.claudeLogURL = claudeLogURL
    }
}

protocol AgentRuntime: AnyObject {
    var name: String { get }
    var isAvailable: Bool { get }
    var availabilityDescription: String { get }

    func makeSession(
        systemPrompt: String,
        workingDirectory: String
    ) -> AgentRuntimeSession

    func sendMessage(
        _ text: String,
        in session: AgentRuntimeSession,
        completion: @escaping (Result<String, Error>) -> Void
    )

    func runOneShot(
        userPrompt: String,
        systemPrompt: String,
        workingDirectory: String,
        completion: @escaping (Result<String, Error>) -> Void
    )

    func runDetachedTask(
        _ request: AgentRuntimeDetachedTaskRequest,
        completion: @escaping (Result<String, Error>) -> Void
    )

    func debugDetachedTaskInvocation(_ request: AgentRuntimeDetachedTaskRequest) -> String?
}

extension AgentRuntime {
    func debugDetachedTaskInvocation(_ request: AgentRuntimeDetachedTaskRequest) -> String? {
        nil
    }
}

enum AgentRuntimeFactory {
    /// UserDefaults key for selecting the Secretary backend: `"cli"` (default) or `"api"`.
    static var backendKey: String {
        get {
            (UserDefaults.standard.string(forKey: "secretaryBackend") ?? "cli")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set { UserDefaults.standard.set(newValue, forKey: "secretaryBackend") }
    }

    static func makeDefault() -> any AgentRuntime {
        switch backendKey {
        case "api":
            let apiRuntime = ClaudeAPIAgentRuntime()
            if apiRuntime.isAvailable { return apiRuntime }
            // Fall through to CLI if API is not configured
            print("[AgentRuntimeFactory] API backend not available, falling back to CLI")
        default:
            break
        }

        let cliRuntime = ClaudeCodeAgentRuntime()
        if cliRuntime.isAvailable { return cliRuntime }
        return UnavailableAgentRuntime(reason: cliRuntime.availabilityDescription)
    }

    static func defaultWorkingDirectory() -> String {
        let cwd = FileManager.default.currentDirectoryPath
        if cwd == "/" || cwd.isEmpty {
            return NSHomeDirectory()
        }
        return cwd
    }
}

final class UnavailableAgentRuntime: AgentRuntime {
    let name = "Unavailable"
    let isAvailable = false
    let availabilityDescription: String

    init(reason: String) {
        self.availabilityDescription = reason
    }

    func makeSession(systemPrompt: String, workingDirectory: String) -> AgentRuntimeSession {
        AgentRuntimeSession(systemPrompt: systemPrompt, workingDirectory: workingDirectory)
    }

    func sendMessage(
        _ text: String,
        in session: AgentRuntimeSession,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        completion(.failure(RuntimeError.unavailable(availabilityDescription)))
    }

    func runOneShot(
        userPrompt: String,
        systemPrompt: String,
        workingDirectory: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        completion(.failure(RuntimeError.unavailable(availabilityDescription)))
    }

    func runDetachedTask(
        _ request: AgentRuntimeDetachedTaskRequest,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        completion(.failure(RuntimeError.unavailable(availabilityDescription)))
    }

    enum RuntimeError: LocalizedError {
        case unavailable(String)

        var errorDescription: String? {
            switch self {
            case .unavailable(let reason):
                return reason
            }
        }
    }
}
