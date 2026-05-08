import Foundation
import Observation
import AppKit

/// A saved agent conversation session.
struct AgentSession: Identifiable, Codable, Comparable {
    let id: String              // timestamp-based ID (e.g. "2026-03-08_23-02-46")
    let date: Date
    let personaName: String
    let personaEmoji: String
    var messages: [[String: String]]   // [{role: user/assistant, content: ...}]

    var turnCount: Int { messages.count / 2 }

    var preview: String {
        // Show the first user message as preview
        guard let first = messages.first(where: { $0["role"] == "user" }),
              let content = first["content"] else { return "(empty)" }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 80 { return trimmed }
        return String(trimmed.prefix(80)) + "…"
    }

    static func < (lhs: AgentSession, rhs: AgentSession) -> Bool {
        lhs.date > rhs.date   // newest first
    }
}

/// Manages agent session persistence to `agent-sessions/{timestamp}.json`.
@Observable
final class AgentSessionManager {
    var sessions: [AgentSession] = []

    var groupedByDay: [(String, [AgentSession])] {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        let grouped = Dictionary(grouping: sessions) { formatter.string(from: $0.date) }
        return grouped.sorted { a, b in
            guard let da = a.value.first?.date, let db = b.value.first?.date else { return false }
            return da > db
        }
    }

    private let sessionsDir: String
    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f
    }()

    init() {
        sessionsDir = DataDirectory.agentSessions
    }

    // MARK: - Save

    /// Save a conversation as a new session. Returns the session ID.
    @discardableResult
    func save(messages: [[String: String]], personaName: String, personaEmoji: String) -> String {
        let timestamp = dateFormatter.string(from: Date())
        let session = AgentSession(
            id: timestamp,
            date: Date(),
            personaName: personaName,
            personaEmoji: personaEmoji,
            messages: messages
        )

        let path = "\(sessionsDir)/\(timestamp).json"
        if let data = try? JSONEncoder().encode(session) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("[AgentSessionManager] Saved session \(timestamp) (\(session.turnCount) turns)")
        }

        refresh()
        return timestamp
    }

    /// Update an existing session (e.g. after new turns).
    func update(_ sessionId: String, messages: [[String: String]]) {
        let path = "\(sessionsDir)/\(sessionId).json"
        guard FileManager.default.fileExists(atPath: path),
              var session = load(sessionId) else { return }

        session.messages = messages
        if let data = try? JSONEncoder().encode(session) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
        refresh()
    }

    // MARK: - Load

    /// Load a specific session by ID.
    func load(_ sessionId: String) -> AgentSession? {
        let path = "\(sessionsDir)/\(sessionId).json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let session = try? JSONDecoder().decode(AgentSession.self, from: data) else {
            return nil
        }
        return session
    }

    /// Refresh the sessions list from disk.
    func refresh() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: sessionsDir) else {
            sessions = []
            return
        }

        var result: [AgentSession] = []
        for entry in entries where entry.hasSuffix(".json") {
            let path = "\(sessionsDir)/\(entry)"
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let session = try? JSONDecoder().decode(AgentSession.self, from: data) else {
                continue
            }
            if !session.messages.isEmpty {
                result.append(session)
            }
        }
        sessions = result.sorted()
    }

    // MARK: - Delete

    func delete(_ session: AgentSession) {
        let path = "\(sessionsDir)/\(session.id).json"
        try? FileManager.default.removeItem(atPath: path)
        refresh()
    }

    func deleteAll() {
        for session in sessions { delete(session) }
    }

    // MARK: - Copy

    func copyConversation(_ session: AgentSession) {
        var lines: [String] = []
        for msg in session.messages {
            let role = msg["role"] == "user" ? "You" : session.personaName
            if let content = msg["content"] {
                lines.append("\(role): \(content)")
            }
        }
        let text = lines.joined(separator: "\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
