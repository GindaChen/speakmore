import SwiftUI

/// Agents tab — manage and configure agent personas.
/// Shows a list of personas with the ability to edit, add, and delete.
struct AgentsView: View {
    var engine: TranscriptionEngine

    @State private var editingPersona: AgentPersona?
    @State private var isAddingNew: Bool = false

    private var personaManager: PersonaManager {
        engine.agentService.personaManager
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Agent Personas")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                Spacer()
                Button {
                    isAddingNew = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("New Agent")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
            .padding(20)

            Divider()

            // Persona list
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(personaManager.personas) { persona in
                        PersonaCard(
                            persona: persona,
                            isActive: persona.id == engine.agentService.persona.id,
                            onActivate: {
                                engine.agentService.switchPersona(persona)
                            },
                            onEdit: {
                                editingPersona = persona
                            },
                            onDelete: {
                                personaManager.deletePersona(persona.id)
                            }
                        )
                    }
                }
                .padding(20)
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
        .sheet(item: $editingPersona) { persona in
            PersonaEditorSheet(personaManager: personaManager, persona: persona)
        }
        .sheet(isPresented: $isAddingNew) {
            PersonaEditorSheet(personaManager: personaManager, persona: nil)
        }
    }
}

// MARK: - Persona Card

struct PersonaCard: View {
    let persona: AgentPersona
    let isActive: Bool
    let onActivate: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            // Avatar
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: persona.accentColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 40, height: 40)

                Text(persona.emoji)
                    .font(.system(size: 20))
            }

            // Info
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(persona.name)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))

                    if isActive {
                        Text("ACTIVE")
                            .font(.system(size: 8, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.green.cornerRadius(4))
                    }
                }

                Text(persona.systemPrompt.prefix(80) + (persona.systemPrompt.count > 80 ? "…" : ""))
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            // Actions
            HStack(spacing: 6) {
                if !isActive {
                    Button("Activate") {
                        onActivate()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    onEdit()
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isActive)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isActive
                    ? Color.accentColor.opacity(0.06)
                    : Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isActive ? Color.accentColor.opacity(0.3) : Color.clear, lineWidth: 1)
        )
    }
}

// MARK: - Persona Editor Sheet

struct PersonaEditorSheet: View {
    let personaManager: PersonaManager
    let persona: AgentPersona?  // nil = creating new

    @State private var name: String = ""
    @State private var emoji: String = "🤖"
    @State private var systemPrompt: String = ""
    @State private var color1: String = "#8B5CF6"
    @State private var color2: String = "#6366F1"

    @Environment(\.dismiss) private var dismiss

    var isNew: Bool { persona == nil }

    var body: some View {
        VStack(spacing: 16) {
            Text(isNew ? "New Agent Persona" : "Edit Persona")
                .font(.system(size: 16, weight: .bold, design: .rounded))

            Form {
                TextField("Name", text: $name)
                TextField("Emoji", text: $emoji)
                Text("System Prompt")
                TextEditor(text: $systemPrompt)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 120)
                    .border(Color.secondary.opacity(0.2))

                TextField("Color 1 (hex)", text: $color1)
                TextField("Color 2 (hex)", text: $color2)
                // Preview
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: color1), Color(hex: color2)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 20, height: 20)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(isNew ? "Create" : "Save") {
                    if isNew {
                        personaManager.addPersona(
                            name: name,
                            emoji: emoji,
                            systemPrompt: systemPrompt,
                            accentHex: [color1, color2]
                        )
                    } else if let id = persona?.id {
                        personaManager.updatePersona(id, name: name, emoji: emoji, systemPrompt: systemPrompt)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.isEmpty || systemPrompt.isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 420, minHeight: 350)
        .onAppear {
            if let p = persona {
                name = p.name
                emoji = p.emoji
                systemPrompt = p.systemPrompt
                color1 = p.accentHex.first ?? "#8B5CF6"
                color2 = p.accentHex.last ?? "#6366F1"
            }
        }
    }
}
