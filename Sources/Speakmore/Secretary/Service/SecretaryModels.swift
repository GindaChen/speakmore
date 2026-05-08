import Foundation

/// Shared secretary data models used across UI, planning, and execution flows.
enum SecretaryTriggerMode: String, CaseIterable, Codable {
    case explicitCommit
    case automatic

    var title: String {
        switch self {
        case .explicitCommit:
            return "Explicit Commit"
        case .automatic:
            return "Automatic Detection"
        }
    }
}

struct SecretaryIntentDecision: Codable, Equatable {
    var addressed: Bool
    var readyToAct: Bool
    var confidence: Double
    var reason: String
}

struct PlannedTaskSeed: Equatable {
    let title: String
    let description: String
}

/// A task identified by the secretary agent.
struct SecretaryTask: Identifiable, Codable {
    let id: String
    var title: String
    var description: String
    var status: TaskStatus
    var result: String?
    var createdAt: Date

    enum TaskStatus: String, Codable {
        case pending, running, done, failed
    }

    var statusIcon: String {
        switch status {
        case .pending: return "☐"
        case .running: return "⏳"
        case .done: return "☑"
        case .failed: return "✗"
        }
    }
}
