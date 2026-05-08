import SwiftUI
import AppKit

/// Notification for spawning new agent panels
extension Notification.Name {
    static let toggleAgentPanel = Notification.Name("toggleAgentPanel")
}

/// Standalone view for a spawned agent panel.
/// Each spawned panel has its own AgentService instance.
struct SpawnedAgentPanelView: View {
    let persona: AgentPersona
    @State var agentService: AgentService
    @State private var inputText: String = ""
    let onClose: () -> Void

    init(persona: AgentPersona, onClose: @escaping () -> Void) {
        self.persona = persona
        self._agentService = State(initialValue: {
            let svc = AgentService()
            svc.switchPersona(persona)
            return svc
        }())
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: persona.accentColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 24, height: 24)
                    Text(persona.emoji)
                        .font(.system(size: 12))
                }

                Text(persona.name)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)

                Spacer()

                // Status dot
                if agentService.isProcessing {
                    ProgressView()
                        .controlSize(.mini)
                }

                // Close button
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary.opacity(0.5))
                }
                .buttonStyle(.borderless)
                .help("Close panel")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.3)

            // Response area
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if agentService.responseText.isEmpty && !agentService.isProcessing {
                            Text("Send a message below")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.tertiary)
                                .italic()
                                .padding(.vertical, 10)
                        } else if !agentService.responseText.isEmpty {
                            Text(agentService.responseText)
                                .font(.system(size: 13, weight: .regular, design: .rounded))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .lineSpacing(3)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .frame(minHeight: 80)
                .onChange(of: agentService.responseText) { _, _ in
                    withAnimation(.easeOut(duration: 0.1)) {
                        proxy.scrollTo("bottom")
                    }
                }
            }

            Divider().opacity(0.3)

            // Input area
            HStack(spacing: 6) {
                TextField("Type a message…", text: $inputText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .rounded))
                    .onSubmit { sendMessage() }

                Button {
                    sendMessage()
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 11))
                        .foregroundColor(inputText.isEmpty ? .secondary : Color.accentColor)
                }
                .buttonStyle(.borderless)
                .disabled(inputText.isEmpty || agentService.isProcessing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.25), radius: 15, x: 0, y: 6)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(
                    LinearGradient(
                        colors: persona.accentColors.map { $0.opacity(0.3) },
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }

    private func sendMessage() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        inputText = ""

        agentService.send(
            transcript: text,
            onChunk: { _ in },
            completion: { result in
                if case .failure(let err) = result {
                    print("[SpawnedAgent:\(persona.name)] Error: \(err.localizedDescription)")
                }
            }
        )
    }
}
