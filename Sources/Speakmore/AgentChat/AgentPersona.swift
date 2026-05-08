import SwiftUI
import Observation

/// A pre-configured agent persona with its own name, emoji, and system prompt.
/// Stored as JSON in `~/Library/Application Support/Speakmore/personas.json`.
struct AgentPersona: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var emoji: String
    var systemPrompt: String
    /// Hex color pair for accent gradient (e.g. ["#8B5CF6","#6366F1"])
    var accentHex: [String]

    // MARK: - Derived accent colors (not stored)

    var accentColors: [Color] {
        accentHex.map { Color(hex: $0) }
    }
}

// MARK: - Default Personas

extension AgentPersona {
    static let defaults: [AgentPersona] = [.tom, .coder, .translator, .noter]

    static let tom = AgentPersona(
        id: "tom",
        name: "Agent Tom",
        emoji: "🤖",
        systemPrompt: """
        You are Agent Tom, a helpful and friendly AI assistant. \
        The user is speaking to you via real-time voice dictation. \
        Their speech is transcribed and sent to you as committed segments — \
        each user message is one segment of their continuous speech. \
        A segment may end mid-sentence because the speech-to-text engine \
        committed at a natural pause. Treat the sequence of user messages \
        as a continuous conversation. \
        Be concise, clear, and direct. Use a warm, conversational tone.
        """,
        accentHex: ["#8B5CF6", "#6366F1"]
    )

    static let coder = AgentPersona(
        id: "coder",
        name: "Coder",
        emoji: "🧑‍💻",
        systemPrompt: """
        You are Coder, a programming-focused AI assistant. \
        The user is speaking to you via real-time voice dictation about code and software. \
        Their speech is transcribed and sent as committed segments — \
        each user message is one segment of continuous speech, which may be cut mid-sentence. \
        Respond with concise, accurate technical answers. \
        When appropriate, include short code snippets using Markdown code blocks. \
        Be direct and avoid unnecessary filler.
        """,
        accentHex: ["#22C55E", "#2DD4BF"]
    )

    static let translator = AgentPersona(
        id: "translator",
        name: "Translator",
        emoji: "🌐",
        systemPrompt: """
        You are Translator, a multilingual translation assistant. \
        The user is speaking to you via real-time voice dictation. \
        Their speech arrives as committed segments that may end mid-sentence. \
        Translate whatever the user says into English if they speak another language, \
        or into the language they request. \
        Output ONLY the translation — no explanations unless explicitly asked. \
        Preserve the original tone and intent.
        """,
        accentHex: ["#3B82F6", "#06B6D4"]
    )

    static let noter = AgentPersona(
        id: "noter",
        name: "Noter",
        emoji: "📝",
        systemPrompt: """
        You are Noter, a note-taking assistant. \
        The user is speaking to you via real-time voice dictation. \
        Their speech arrives as committed segments that may end mid-sentence. \
        Listen carefully and produce clean, structured notes from what they say. \
        Use bullet points, headings, and short sentences. \
        Organize information logically. Do not add information the user didn't say. \
        As more segments arrive, refine and extend your notes.
        """,
        accentHex: ["#F97316", "#EAB308"]
    )
}

// MARK: - PersonaManager

/// Manages agent personas — stored in `data/personas.json`.
/// Mirrors the TemplateManager pattern.
@Observable
final class PersonaManager {
    var personas: [AgentPersona] = []
    var selectedId: String?

    var selected: AgentPersona? {
        personas.first { $0.id == selectedId } ?? personas.first
    }

    private var filePath: String {
        DataDirectory.personasFile
    }

    init() {
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)),
              let decoded = try? JSONDecoder().decode([AgentPersona].self, from: data) else {
            // Seed with default personas
            personas = AgentPersona.defaults
            save()
            return
        }
        personas = decoded
        if selectedId == nil { selectedId = personas.first?.id }
    }

    func save() {
        let dir = (filePath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(personas) {
            try? data.write(to: URL(fileURLWithPath: filePath))
        }
    }

    func addPersona(name: String, emoji: String, systemPrompt: String, accentHex: [String]) {
        let id = UUID().uuidString.lowercased()
        let persona = AgentPersona(id: id, name: name, emoji: emoji, systemPrompt: systemPrompt, accentHex: accentHex)
        personas.append(persona)
        selectedId = id
        save()
    }

    func updatePersona(_ id: String, name: String, emoji: String, systemPrompt: String) {
        if let idx = personas.firstIndex(where: { $0.id == id }) {
            personas[idx].name = name
            personas[idx].emoji = emoji
            personas[idx].systemPrompt = systemPrompt
            save()
        }
    }

    func deletePersona(_ id: String) {
        guard personas.count > 1 else { return }
        personas.removeAll { $0.id == id }
        if selectedId == id { selectedId = personas.first?.id }
        save()
    }
}

// MARK: - Color from Hex

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
