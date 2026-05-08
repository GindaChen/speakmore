import Foundation
import Observation

/// A prompt template for polishing transcripts.
struct PromptTemplate: Identifiable, Codable {
    var id: String
    var name: String
    var prompt: String
    var createdAt: String?
}

/// Manages prompt templates — stored in `data/templates.json`.
/// File-based, no database.
@Observable
final class TemplateManager {
    var templates: [PromptTemplate] = []
    var selectedId: String?

    var selected: PromptTemplate? {
        templates.first { $0.id == selectedId } ?? templates.first
    }

    private var filePath: String {
        DataDirectory.templatesFile
    }

    init() {
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)),
              let decoded = try? JSONDecoder().decode([PromptTemplate].self, from: data) else {
            // Create default template if none exists
            let defaultTemplate = PromptTemplate(
                id: "default-polish",
                name: "Polish (grammar)",
                prompt: "Fix grammar, spelling, and punctuation. Remove filler words (um, uh, like, you know). Keep the same language, meaning, and tone. Do NOT add commentary, notes, headings, or explanations. Reply with ONLY the corrected text.\n\n{{user_message}}"
            )
            templates = [defaultTemplate]
            save()
            return
        }
        templates = decoded
        if selectedId == nil { selectedId = templates.first?.id }
    }

    func save() {
        let dir = (filePath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(templates) {
            try? data.write(to: URL(fileURLWithPath: filePath))
        }
    }

    func addTemplate(name: String, prompt: String) {
        let id = UUID().uuidString.lowercased()
        let template = PromptTemplate(id: id, name: name, prompt: prompt)
        templates.append(template)
        selectedId = id
        save()
    }

    func updateTemplate(_ id: String, name: String, prompt: String) {
        if let idx = templates.firstIndex(where: { $0.id == id }) {
            templates[idx].name = name
            templates[idx].prompt = prompt
            save()
        }
    }

    func deleteTemplate(_ id: String) {
        guard templates.count > 1 else { return }
        templates.removeAll { $0.id == id }
        if selectedId == id { selectedId = templates.first?.id }
        save()
    }
}
