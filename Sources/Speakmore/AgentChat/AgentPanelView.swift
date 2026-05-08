import SwiftUI

/// Floating panel showing Agent Tom's streaming response.
/// Appears adjacent to the dictation overlay when agent mode is active.
struct AgentPanelView: View {
    var engine: TranscriptionEngine
    @State private var baseSize: CGSize = CGSize(width: 300, height: 250)

    var body: some View {
        VStack(spacing: 0) {
            headerArea
            Divider().opacity(0.3)
            responseArea
            Divider().opacity(0.3)
            footerArea
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.3), radius: 20, x: 0, y: 8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(
                    LinearGradient(
                        colors: engine.agentService.isProcessing
                            ? [Color.green.opacity(0.5), Color.teal.opacity(0.4)]
                            : engine.agentService.persona.accentColors.map { $0.opacity(0.3) },
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }

    // MARK: - Header

    private var headerArea: some View {
        HStack(spacing: 8) {
            // Agent avatar — uses persona emoji + accent colors
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: engine.agentService.persona.accentColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 24, height: 24)

                Text(engine.agentService.persona.emoji)
                    .font(.system(size: 12))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(engine.agentService.persona.name)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)

                Text("\(statusText) · \(engine.agentService.runtimeName)")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(statusColor)
            }

            Spacer()

            // Persona picker
            Menu {
                ForEach(engine.agentService.personaManager.personas) { persona in
                    Button {
                        engine.agentService.switchPersona(persona)
                    } label: {
                        HStack {
                            Text("\(persona.emoji) \(persona.name)")
                            if persona.id == engine.agentService.persona.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "person.2.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary.opacity(0.7))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Switch agent persona")

            // Status dot
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
                .shadow(color: engine.agentService.isProcessing ? .green.opacity(0.6) : .clear, radius: 3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Response

    private var responseArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    // Show the user's message that was sent
                    if !engine.agentService.lastSentTranscript.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("You said:")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                            Text(engine.agentService.lastSentTranscript)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.primary.opacity(0.7))
                                .italic()
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                        Divider().opacity(0.2)
                    }

                    // Agent response
                    if engine.agentService.responseText.isEmpty && !engine.agentService.isProcessing
                        && engine.agentService.lastSentTranscript.isEmpty {
                        VStack(spacing: 8) {
                            Text("👋")
                                .font(.system(size: 28))
                            Text("Speak to me!")
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(.tertiary)
                                .italic()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                    } else if engine.agentService.isProcessing && engine.agentService.responseText.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Thinking...")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else if !engine.agentService.responseText.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(engine.agentService.persona.emoji) \(engine.agentService.persona.name):")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(.purple)
                            Text(engine.agentService.responseText)
                                .font(.system(size: 13, weight: .regular, design: .rounded))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .lineSpacing(3)
                        }
                    }

                    Color.clear.frame(height: 1).id("agentBottom")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .frame(minHeight: 100)
            .onChange(of: engine.agentService.responseText) { _, _ in
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo("agentBottom")
                }
            }
        }
    }

    // MARK: - Footer

    private var footerArea: some View {
        VStack(spacing: 6) {
            // Spawn buttons for other personas
            let otherPersonas = engine.agentService.personaManager.personas.filter { $0.id != engine.agentService.persona.id }
            if !otherPersonas.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(otherPersonas) { persona in
                            Button {
                                NotificationCenter.default.post(
                                    name: .toggleAgentPanel,
                                    object: nil,
                                    userInfo: ["persona": persona]
                                )
                            } label: {
                                HStack(spacing: 3) {
                                    Text(persona.emoji)
                                        .font(.system(size: 10))
                                    Text(persona.name)
                                        .font(.system(size: 9, weight: .medium, design: .rounded))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.secondary.opacity(0.08))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.borderless)
                            .help("Toggle \(persona.name) panel")
                        }
                    }
                }
                .padding(.horizontal, 14)
            }

            HStack(spacing: 8) {
                // Conversation indicator
                let turnCount = engine.agentService.messages.count / 2
                Text(turnCount > 0 ? "\(turnCount) turn\(turnCount == 1 ? "" : "s")" : "New chat")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary.opacity(0.6))

                Spacer()

                // Clear conversation
                Button {
                    engine.agentService.reset()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9))
                        Text("Clear")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                    }
                    .foregroundStyle(.secondary.opacity(0.6))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.borderless)
                .help("Clear agent conversation")
            }
            .padding(.horizontal, 14)
        }
        .padding(.vertical, 6)
    }

    // MARK: - Status

    private var statusText: String {
        if engine.agentService.isProcessing { return "Thinking..." }
        if engine.agentService.responseText.isEmpty { return "Waiting" }
        return "Ready"
    }

    private var statusColor: Color {
        if engine.agentService.isProcessing { return .green }
        if engine.agentService.responseText.isEmpty { return .gray }
        return .purple
    }
}
