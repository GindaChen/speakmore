import Foundation

/// Generic record for an agent/process run tracked by the app.
struct AgentRunRecord: Identifiable {
    let id: String
    let ownerId: String
    let title: String
    var status: SecretaryTask.TaskStatus
    var logURL: URL
    var startedAt: Date
    var logText: String
    var lastLines: [String]

    var claudeLogURL: URL {
        DetachedProcessLauncher.defaultClaudeLogURL(for: logURL)
    }
}
