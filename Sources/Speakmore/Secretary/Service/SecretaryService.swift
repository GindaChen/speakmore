import Foundation
import Observation

/// Base observable secretary coordinator state and persistent settings.
/// Secretary Mode: passively listens to transcript, detects triggers via LLM intent,
/// plans tasks, and spawns background agents that write to log files.
@Observable
final class SecretaryService {
    let runtime: any AgentRuntime
    let workingDirectory: String
    let planningExecutor: (_ prompt: String, _ systemPrompt: String, _ completion: @escaping (Result<String, Error>) -> Void) -> Void

    var isListening: Bool = false
    var agentState: AgentState = .idle
    var triggerMode: SecretaryTriggerMode = .explicitCommit
    var tasks: [SecretaryTask] = []
    var agentRuns: [AgentRunRecord] = []
    var planningOutput: String = ""
    var lastPlanningPrompt: String = ""
    var liveDraftText: String = ""
    var lastAddressedText: String = ""
    /// Cached screen context (OCR text from frontmost window), refreshed before intent checks.
    var lastScreenContext: String?
    var lastUnderstanding: String = ""
    var lastPlannedContextFingerprint: String = ""
    var hasPendingAddressedContinuation: Bool = false
    var lastIntentDecision = SecretaryIntentDecision(
        addressed: false,
        readyToAct: false,
        confidence: 0,
        reason: "Waiting for transcript"
    )
    var runtimeDescription: String { runtime.availabilityDescription }

    var transcriptBuffer: [String] = []
    var pendingManualCommittedText: String?
    var intentDebounce: DispatchWorkItem?
    var pendingIntentReplayText: String?
    var pendingAddressedContinuationDeadline: Date?
    var agentRunMonitorWorkItem: DispatchWorkItem?
    let addressedContinuationWindow: TimeInterval = 12

    // MARK: - Single-agent session loop

    /// The working directory for the current agent session.
    var currentSessionDirectory: String?
    /// The live agent session used for multi-turn execution.
    var agentSession: AgentRuntimeSession?

    var agentsLogDir: URL {
        let base = URL(fileURLWithPath: DataDirectory.root)
        let dir = base.appendingPathComponent("agents", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    let backgroundLogWriteQueue = DispatchQueue(
        label: "Speakmore.SecretaryService.BackgroundLog",
        qos: .utility
    )

    enum AgentState: String {
        case idle = "Idle"
        case listening = "Listening"
        case planning = "Planning"
        case executing = "Executing"
    }

    /// Legacy Anthropic API key. Runtime-backed planning can work without it.
    static var apiKey: String {
        get { UserDefaults.standard.string(forKey: "claudeApiKey") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "claudeApiKey") }
    }

    /// Claude-family model hint used by the runtime backend.
    static var model: String {
        get { UserDefaults.standard.string(forKey: "claudeModel") ?? "claude-sonnet-4-6" }
        set { UserDefaults.standard.set(newValue, forKey: "claudeModel") }
    }

    /// Planning API provider: "anthropic", "openai-compatible", or "chatjimmy"
    static var planningProvider: String {
        get { UserDefaults.standard.string(forKey: "planningProvider") ?? "anthropic" }
        set { UserDefaults.standard.set(newValue, forKey: "planningProvider") }
    }

    /// Custom base URL for OpenAI-compatible planning (e.g. "https://api.deepinfra.com/v1")
    static var planningEndpoint: String {
        get { UserDefaults.standard.string(forKey: "planningEndpoint") ?? "https://api.openai.com/v1" }
        set { UserDefaults.standard.set(newValue, forKey: "planningEndpoint") }
    }

    /// API key for OpenAI-compatible planning endpoint
    static var planningApiKey: String {
        get { UserDefaults.standard.string(forKey: "planningApiKey") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "planningApiKey") }
    }

    /// Model for OpenAI-compatible planning
    static var planningModel: String {
        get { UserDefaults.standard.string(forKey: "planningModel") ?? "meta-llama/Meta-Llama-3.1-70B-Instruct" }
        set { UserDefaults.standard.set(newValue, forKey: "planningModel") }
    }

    /// Planning request timeout in seconds (default: 120)
    static var planningTimeout: Double {
        get {
            let v = UserDefaults.standard.double(forKey: "planningTimeout")
            return v > 0 ? v : 120
        }
        set { UserDefaults.standard.set(newValue, forKey: "planningTimeout") }
    }

    /// OpenAI API key — used exclusively for fast intent detection
    static var openAIApiKey: String {
        get { UserDefaults.standard.string(forKey: "openAIApiKey") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "openAIApiKey") }
    }

    /// OpenAI model used for intent detection (fast + cheap)
    static var intentModel: String {
        get { UserDefaults.standard.string(forKey: "intentModel") ?? "gpt-4o-mini" }
        set { UserDefaults.standard.set(newValue, forKey: "intentModel") }
    }

    static var intentThreshold: Double {
        get {
            let storedValue = UserDefaults.standard.double(forKey: "wakeIntentThreshold")
            return storedValue > 0 ? storedValue : 0.6
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "wakeIntentThreshold")
        }
    }

    /// Digital Twin mode: auto-start listening on app launch
    static var autoStartListening: Bool {
        get { UserDefaults.standard.bool(forKey: "dtAutoStartListening") }
        set { UserDefaults.standard.set(newValue, forKey: "dtAutoStartListening") }
    }

    /// Wake words edited in Settings (comma-separated, stored as array)
    var wakeWords: [String] {
        get {
            let raw = UserDefaults.standard.string(forKey: "agentWakeWords")
                ?? "Agent Tom,Hey Tom,Tom,"
            return raw
                .components(separatedBy: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        set {
            UserDefaults.standard.set(
                newValue.joined(separator: ","),
                forKey: "agentWakeWords"
            )
        }
    }

    var customSystemPrompt: String {
        get { UserDefaults.standard.string(forKey: "agentSystemPrompt") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "agentSystemPrompt") }
    }

    var effectiveSystemPrompt: String {
        let custom = customSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? defaultSystemPrompt : custom
    }

    let defaultSystemPrompt = """
    You are Agent Tom, an intelligent secretary assistant embedded in a macOS dictation app. \
    You passively listen to conversations and act when the user addresses you directly.

    When triggered, analyze the recent conversation context and extract actionable tasks. \
    Respond ONLY with valid JSON in this format:

    {
      "understanding": "Brief summary of what the user wants",
      "tasks": [
        {"id": "t1", "title": "Short task title", "description": "What to do in detail"},
        {"id": "t2", "title": "...", "description": "..."}
      ]
    }

    Rules:
    - Extract concrete, actionable tasks from the conversation
    - Each task should be independently executable
    - Keep titles short (under 60 chars)
    - If the user is just chatting and not giving directives, return an empty tasks array
    - Always include your understanding of the context
    """

    /// The effective planning API key for the active provider.
    static var effectivePlanningApiKey: String {
        switch planningProvider {
        case "openai-compatible": return planningApiKey
        case "chatjimmy": return "chatjimmy"  // no key needed
        default: return apiKey
        }
    }

    init(
        runtime: any AgentRuntime = AgentRuntimeFactory.makeDefault(),
        workingDirectory: String = AgentRuntimeFactory.defaultWorkingDirectory(),
        planningExecutor: ((_ prompt: String, _ systemPrompt: String, _ completion: @escaping (Result<String, Error>) -> Void) -> Void)? = nil
    ) {
        self.runtime = runtime
        self.workingDirectory = workingDirectory
        if let planningExecutor {
            self.planningExecutor = planningExecutor
        } else {
            self.planningExecutor = { [workingDirectory] prompt, systemPrompt, completion in
                switch SecretaryService.planningProvider {
                case "openai-compatible":
                    Self.callPlanningOpenAI(
                        apiKey: SecretaryService.planningApiKey,
                        model: SecretaryService.planningModel,
                        endpoint: SecretaryService.planningEndpoint,
                        userMessage: prompt,
                        systemPrompt: systemPrompt,
                        timeout: SecretaryService.planningTimeout,
                        completion: completion
                    )
                case "chatjimmy":
                    Self.callPlanningChatJimmy(
                        endpoint: PolishService.endpoint,
                        model: PolishService.model,
                        userMessage: prompt,
                        systemPrompt: systemPrompt,
                        timeout: SecretaryService.planningTimeout,
                        completion: completion
                    )
                default:
                    Self.callPlanningClaude(
                        apiKey: SecretaryService.apiKey,
                        model: SecretaryService.model,
                        userMessage: prompt,
                        systemPrompt: systemPrompt,
                        workingDirectory: workingDirectory,
                        timeout: SecretaryService.planningTimeout,
                        completion: completion
                    )
                }
            }
        }
    }
}
