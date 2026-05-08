import Foundation

/// Centralised data directory for Speakmore.
///
/// macOS: `~/Library/Application Support/Speakmore/`
///
/// Sub-paths:
///   - `recordings/{timestamp}/`  — audio + transcripts
///   - `templates.json`           — prompt templates
enum DataDirectory {
    /// Root data directory — created on first access.
    static let root: String = {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        let dir = appSupport.appendingPathComponent("Speakmore").path
        try? FileManager.default.createDirectory(
            atPath: dir,
            withIntermediateDirectories: true
        )
        return dir
    }()

    /// `{root}/recordings/`
    static var recordings: String {
        let dir = "\(root)/recordings"
        try? FileManager.default.createDirectory(
            atPath: dir,
            withIntermediateDirectories: true
        )
        return dir
    }

    /// `{root}/templates.json`
    static var templatesFile: String {
        "\(root)/templates.json"
    }

    /// `{root}/personas.json`
    static var personasFile: String {
        "\(root)/personas.json"
    }

    /// `{root}/agent-sessions/`
    static var agentSessions: String {
        let dir = "\(root)/agent-sessions"
        try? FileManager.default.createDirectory(
            atPath: dir,
            withIntermediateDirectories: true
        )
        return dir
    }

    /// `{root}/secretary-sessions/`
    static var secretarySessions: String {
        let dir = "\(root)/secretary-sessions"
        try? FileManager.default.createDirectory(
            atPath: dir,
            withIntermediateDirectories: true
        )
        return dir
    }

    /// Creates `{root}/secretary-sessions/{ISO8601-timestamp}-{short-uuid}/` and returns the path.
    static func newSecretarySessionDirectory() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withFractionalSeconds]
        let timestamp = formatter.string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let shortUUID = UUID().uuidString.prefix(8)
        let dir = "\(secretarySessions)/\(timestamp)-\(shortUUID)"
        try? FileManager.default.createDirectory(
            atPath: dir,
            withIntermediateDirectories: true
        )
        return dir
    }
}
