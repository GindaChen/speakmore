import SwiftUI

/// Unified floating panel that shows *either* the dictation transcript *or*
/// the agent conversation, toggled by Right Shift (engine.interactionMode).
///
/// Layout:
///   ┌──────────────────────────────────┐
///   │  [status] mode-badge  [pin][⚙︎]  │  ← shared header
///   │  ▁▂▃▅▇ waveform ▇▅▃▂▁          │  ← always visible
///   ├──────────────────────────────────┤
///   │  Dictation transcript   ← or →   │  ← mode-dependent
///   │  Agent response area             │
///   ├──────────────────────────────────┤
///   │  toolbar / footer                │  ← mode-dependent
///   └──────────────────────────────────┘
struct UnifiedPanelView: View {
    var engine: TranscriptionEngine
    @AppStorage("polishEnabled") private var polishEnabled: Bool = false
    @AppStorage("panelDarkness") private var panelDarkness: Double = 0.55
    @AppStorage("panelBlur") private var panelBlur: Double = 0.6
    @State private var isShowingErrorDetails = false

    var body: some View {
        VStack(spacing: 0) {
            headerArea
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Divider().opacity(0.3)

            // Mode-dependent content (clips when panel is small — header always wins)
            if engine.isAgentMode {
                agentContentArea
                    .frame(minHeight: 0)
                    .clipped()
                Divider().opacity(0.3)
                agentFooterArea
            } else {
                dictationContentArea
                    .frame(minHeight: 0)
                    .clipped()
            }
        }
        .frame(minWidth: 10, minHeight: 10)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.black.opacity(panelDarkness))
                .background(
                    RoundedRectangle(cornerRadius: 20)
                        .fill(.ultraThinMaterial)
                        .opacity(panelBlur)
                )
                .shadow(color: .black.opacity(0.3), radius: 20, x: 0, y: 8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(alignment: .top) {
            if let errorMessage = currentErrorMessage {
                floatingErrorOverlay(errorMessage)
                    .padding(.top, 42)
                    .padding(.horizontal, 14)
                    .zIndex(10)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(
                    LinearGradient(
                        colors: borderColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .animation(.easeInOut(duration: 0.2), value: engine.isAgentMode)
    }

    private var borderColors: [Color] {
        if engine.isSecretaryMode {
            return [Color.indigo.opacity(0.5), Color.purple.opacity(0.4)]
        } else if engine.isAgentMode {
            return [Color.green.opacity(0.5), Color.teal.opacity(0.4)]
        } else if engine.isRecording {
            return [Color.purple.opacity(0.4), Color.blue.opacity(0.3)]
        } else {
            return [Color.white.opacity(0.15), Color.white.opacity(0.05)]
        }
    }

    // MARK: - Header

    private var headerArea: some View {
        HStack(spacing: 6) {
            // Status dot
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .shadow(color: engine.isRecording ? .red.opacity(0.6) : .clear, radius: 4)

            Text(statusText)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)

            // Compact audio indicator
            MiniWaveIndicator(
                level: CGFloat(engine.audioLevel),
                isActive: engine.isRecording
            )

            // Mode badge
            Text(engine.isSecretaryMode ? "🗂 Secretary" : engine.isAgentMode ? "🤖 Agent" : "🎙 Dictate")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(engine.isSecretaryMode ? .indigo : engine.isAgentMode ? .green : .purple)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    (engine.isSecretaryMode ? Color.indigo : engine.isAgentMode ? Color.green : Color.purple).opacity(0.12)
                )
                .clipShape(Capsule())

            if engine.autoPasteEnabled && !engine.isAgentMode {
                Text("Auto‑Paste")
                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.blue.opacity(0.12))
                    .clipShape(Capsule())
            }

            Spacer()

            // Commit button (secretary mode only)
            if engine.isSecretaryMode {
                Button {
                    engine.secretaryService.requestExecutionCommit()
                } label: {
                    Image(systemName: "brain")
                        .font(.system(size: 11))
                        .foregroundStyle(.blue.opacity(0.7))
                }
                .buttonStyle(.borderless)
                .disabled(engine.secretaryService.agentState == .planning || SecretaryService.apiKey.isEmpty)
                .help(engine.secretaryService.triggerMode == .explicitCommit ? "Commit" : "Plan")
            }
            
            // Polish toggle (dictation/secretary only)
            if !engine.isAgentMode {
                Button {
                    polishEnabled.toggle()
                    PolishService.isEnabled = polishEnabled
                } label: {
                    Image(systemName: polishEnabled ? "sparkles" : "sparkle")
                        .font(.system(size: 11))
                        .foregroundStyle(polishEnabled ? .purple : .secondary.opacity(0.5))
                }
                .buttonStyle(.borderless)
                .help(polishEnabled ? "Disable LLM polish" : "Enable LLM polish")
            }


            // Cancel (visible when recording)
            if !engine.isIdle && !engine.isAgentMode {
                Button {
                    engine.cancelRecording()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.red.opacity(0.7))
                }
                .buttonStyle(.borderless)
                .help("Cancel dictation")
            }

            // Toggle Workers panel
            Button {
                NotificationCenter.default.post(name: .toggleWorkersPanelVisibility, object: nil)
            } label: {
                Image(systemName: "person.2")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Toggle Workers panel")

            // Toggle Task Panel
            Button {
                NotificationCenter.default.post(name: .toggleSecretaryPanelVisibility, object: nil)
            } label: {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Toggle Tasks panel")

            // Pin toggle
            Button {
                engine.overlayPinned.toggle()
            } label: {
                Image(systemName: engine.overlayPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .foregroundStyle(engine.overlayPinned ? .orange : .secondary.opacity(0.5))
                    .rotationEffect(.degrees(engine.overlayPinned ? 0 : 45))
            }
            .buttonStyle(.borderless)
            .help(engine.overlayPinned ? "Unpin" : "Pin")

            // Settings gear
            Button {
                NSApp.activate(ignoringOtherApps: true)
                if let w = NSApp.windows.first(where: { !($0 is ResizablePanel) && $0.canBecomeMain }) {
                    w.makeKeyAndOrderFront(nil)
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary.opacity(0.6))
            }
            .buttonStyle(.borderless)

            // Close button
            Button {
                engine.cancelRecording()
                NSApp.windows
                    .filter { $0 is ResizablePanel && $0.contentView?.subviews.first?.subviews != nil }
                    .forEach { $0.orderOut(nil) }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary.opacity(0.4))
            }
            .buttonStyle(.borderless)
            .help("Close panel")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func floatingErrorOverlay(_ errorMessage: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isShowingErrorDetails.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Error")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                    Spacer()
                    Image(systemName: isShowingErrorDetails ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.orange.opacity(0.25), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)

            if isShowingErrorDetails {
                ScrollView {
                    Text(errorMessage)
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                .padding(8)
                .background(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.orange.opacity(0.2), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .shadow(color: .black.opacity(0.16), radius: 12, x: 0, y: 6)
    }

    // MARK: - Waveform (removed — replaced by MiniWaveIndicator in header)

    // MARK: - Dictation Content

    private var dictationContentArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if engine.isPolishing {
                        Text("✨ Polishing...")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.purple)
                            .italic()
                    } else if !engine.polishedText.isEmpty {
                        Text(engine.polishedText)
                            .font(.system(size: 14, design: .rounded))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    } else if engine.store.committedSegments.isEmpty && engine.store.partialText.isEmpty {
                        Text(engine.isRecording ? "Listening..." : "Press right cmd to start")
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(.tertiary)
                            .italic()
                    } else {
                        ForEach(Array(engine.store.committedSegments.enumerated()), id: \.offset) { _, seg in
                            Text(seg)
                                .font(.system(size: 14, design: .rounded))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        if !engine.store.partialText.isEmpty {
                            Text(engine.store.partialText)
                                .font(.system(size: 14, design: .rounded))
                                .foregroundStyle(.orange)
                                .italic()
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .frame(minHeight: 0)
            .onChange(of: engine.store.displayText) { _, _ in
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo("bottom")
                }
            }
        }
    }

    // MARK: - Dictation Toolbar (removed — controls moved to header)

    // MARK: - Agent Content

    private var agentContentArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    // Full conversation history
                    let turns = conversationTurns
                    ForEach(Array(turns.enumerated()), id: \.offset) { idx, turn in
                        // User message
                        VStack(alignment: .leading, spacing: 2) {
                            Text("You:")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(.blue.opacity(0.7))
                            HStack(alignment: .top, spacing: 6) {
                                Rectangle()
                                    .fill(Color.blue.opacity(0.4))
                                    .frame(width: 3)
                                Text(turn.userMessage)
                                    .font(.system(size: 13, design: .rounded))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .background(Color.secondary.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }

                        // Agent response
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(engine.agentService.persona.emoji) \(engine.agentService.persona.name):")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(.purple)
                            Text(turn.agentResponse)
                                .font(.system(size: 14, weight: .regular, design: .rounded))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .lineSpacing(3)

                            // Inline copy button for this exchange
                            HStack {
                                Spacer()
                                Button {
                                    let text = "You: \(turn.userMessage)\n\n\(engine.agentService.persona.name): \(turn.agentResponse)"
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(text, forType: .string)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "doc.on.doc")
                                            .font(.system(size: 10))
                                        Text("Copy")
                                            .font(.system(size: 10, weight: .medium, design: .rounded))
                                    }
                                    .foregroundStyle(.secondary.opacity(0.5))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.secondary.opacity(0.06))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.borderless)
                            }
                        }

                        if idx < turns.count - 1 {
                            Divider().opacity(0.2).padding(.vertical, 2)
                        }
                    }

                    // Live partial text — only show what's being spoken right now (uncommitted)
                    if !engine.store.partialText.isEmpty {
                        if !turns.isEmpty {
                            Divider().opacity(0.2).padding(.vertical, 2)
                        }
                        HStack(alignment: .top, spacing: 6) {
                            Rectangle()
                                .fill(Color.orange.opacity(0.4))
                                .frame(width: 3)
                            Text(engine.store.partialText)
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(.orange)
                                .italic()
                        }
                        .padding(8)
                        .background(Color.orange.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    // Processing indicator
                    if engine.agentService.isProcessing && engine.agentService.responseText.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Thinking...")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }

                    // Empty state
                    if turns.isEmpty && !engine.agentService.isProcessing
                        && engine.store.committedSegments.isEmpty && engine.store.partialText.isEmpty {
                        VStack(spacing: 6) {
                            Text("\u{1F44B}")
                                .font(.system(size: 24))
                            Text("Speak to the agent!")
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.tertiary)
                                .italic()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }


                    Color.clear.frame(height: 1).id("agentBottom")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .frame(minHeight: 0)
            .onChange(of: engine.agentService.responseText) { _, _ in
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo("agentBottom")
                }
            }
            .onChange(of: engine.store.displayText) { _, _ in
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo("agentBottom")
                }
            }
            .onChange(of: engine.agentService.messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo("agentBottom")
                }
            }
        }
    }

    // MARK: - Conversation Turn Model

    private struct ConversationTurn {
        let userMessage: String
        let agentResponse: String
    }

    /// Parse messages array into user/agent turn pairs
    private var conversationTurns: [ConversationTurn] {
        var turns: [ConversationTurn] = []
        let msgs = engine.agentService.messages
        var i = 0
        while i + 1 < msgs.count {
            if msgs[i]["role"] == "user", msgs[i + 1]["role"] == "assistant" {
                turns.append(ConversationTurn(
                    userMessage: msgs[i]["content"] ?? "",
                    agentResponse: msgs[i + 1]["content"] ?? ""
                ))
            }
            i += 2
        }
        return turns
    }

    // MARK: - Agent Footer

    private var agentFooterArea: some View {
        HStack(spacing: 8) {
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
                HStack(spacing: 4) {
                    Text(engine.agentService.persona.emoji)
                        .font(.system(size: 12))
                    Text(engine.agentService.persona.name)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8))
                }
                .foregroundStyle(.secondary.opacity(0.7))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            let turnCount = engine.agentService.messages.count / 2
            Text(turnCount > 0 ? "\(turnCount) turn\(turnCount == 1 ? "" : "s")" : "New chat")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary.opacity(0.6))

            Spacer()

            // Copy All (visible with 2+ turns)
            if turnCount >= 2 {
                Button {
                    copyEntireConversation()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(size: 10))
                        Text("Copy All")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                    }
                    .foregroundStyle(.secondary.opacity(0.6))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.borderless)
            }

            // Clear agent conversation
            Button {
                engine.agentService.reset()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10))
                    Text("Clear")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                }
                .foregroundStyle(.secondary.opacity(0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.08))
                .clipShape(Capsule())
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - Copy Helpers

    private func copyEntireConversation() {
        var lines: [String] = []
        for turn in conversationTurns {
            lines.append("You: \(turn.userMessage)")
            lines.append("\(engine.agentService.persona.name): \(turn.agentResponse)")
            lines.append("")
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: - Helpers

    private var statusColor: Color {
        if currentErrorMessage != nil { return .orange }
        switch engine.state {
        case .recording: return .red
        case .connecting: return .orange
        case .polishing: return .purple
        default: return .gray
        }
    }

    private var statusText: String {
        if currentErrorMessage != nil { return "Error" }
        switch engine.state {
        case .recording: return engine.isAgentMode ? "Agent" : "Dictating"
        case .connecting: return "Connecting..."
        case .stopping: return "Committing..."
        case .polishing: return "Polishing..."
        case .idle: return "Ready"
        }
    }

    private var currentErrorMessage: String? {
        let trimmed = engine.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
