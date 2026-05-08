import SwiftUI
import AppKit

extension Notification.Name {
    static let openSecretaryTaskPanel = Notification.Name("openSecretaryTaskPanel")
    static let toggleWorkersPanelVisibility = Notification.Name("toggleWorkersPanelVisibility")
    static let toggleSecretaryPanelVisibility = Notification.Name("toggleSecretaryPanelVisibility")
}

/// Separate floating panel content for one secretary task and its linked worker output.
struct SecretaryTaskOutputPanelView: View {
    var engine: TranscriptionEngine
    let taskId: String
    let onClose: () -> Void

    @State private var refreshTick = 0
    @AppStorage("panelDarkness") private var panelDarkness: Double = 0.55
    @AppStorage("panelBlur") private var panelBlur: Double = 0.6
    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var secretary: SecretaryService { engine.secretaryService }

    private var task: SecretaryTask? {
        secretary.tasks.first(where: { $0.id == taskId })
    }

    private var agent: AgentRunRecord? {
        secretary.agentRuns
            .filter { $0.ownerId == taskId }
            .sorted { $0.startedAt > $1.startedAt }
            .first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.3)
            SecretaryWorkerInteractionDetailView(task: task, agent: agent)
                .id("\(taskId)")
                // .id("\(taskId)-\(refreshTick)")
            Divider().opacity(0.3)
            footer
        }
        .frame(minWidth: 10, idealWidth: 420, minHeight: 10, idealHeight: 620)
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
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.15), .white.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .onReceive(timer) { _ in
            refreshTick += 1
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(task?.title ?? "Task Output")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .lineLimit(1)
            Spacer()
            Text(task?.status.rawValue.capitalized ?? "Unknown")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(statusColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(statusColor.opacity(0.12))
                .clipShape(Capsule())
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let agent {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([agent.logURL, agent.claudeLogURL])
                } label: {
                    Label("Reveal Files", systemImage: "folder")
                }
                .buttonStyle(.plain)

                Button {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: agent.logURL.deletingLastPathComponent().path)
                } label: {
                    Label("Open Folder", systemImage: "folder.badge.gearshape")
                }
                .buttonStyle(.plain)
            }

            Spacer()
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var statusColor: Color {
        switch task?.status {
        case .pending:
            return .yellow
        case .running:
            return .blue
        case .done:
            return .green
        case .failed:
            return .orange
        case nil:
            return .secondary
        }
    }
}

/// Parsed worker interaction view built from Claude JSONL rather than raw logs.
struct SecretaryWorkerInteractionDetailView: View {
    let task: SecretaryTask?
    let agent: AgentRunRecord?

    @State private var expandedEntries: Set<String> = []
    @AppStorage("transcript_showThinking") private var showThinking = true
    @AppStorage("transcript_showSystem") private var showSystem = false
    @AppStorage("transcript_showRateLimit") private var showRateLimit = false

    private var rawTranscript: ClaudeJSONLTranscript {
        guard let agent else { return ClaudeJSONLTranscript(entries: []) }
        return ClaudeJSONLTranscript.load(from: agent.claudeLogURL)
    }

    private var transcript: ClaudeJSONLTranscript {
        var t = rawTranscript
        // Inject actual prompts from the agent log file
        if let agent = agent {
            t = ClaudeJSONLTranscript.withPromptsFromLog(logURL: agent.logURL, transcript: t)
        }
        return t
    }

    private var filteredEntries: [ClaudeJSONLTranscript.Entry] {
        transcript.entries.filter { entry in
            switch entry.kind {
            case .thinking: return showThinking
            case .system: return showSystem
            case .rateLimit: return showRateLimit
            default: return true
            }
        }
    }

    private var primaryText: String {
        if let finalResult = rawTranscript.finalResult, !finalResult.isEmpty {
            return finalResult
        }
        if let assistant = rawTranscript.entries.last(where: {
            if case .assistant = $0.kind { return true }
            if case .result = $0.kind { return true }
            return false
        })?.body, !assistant.isEmpty {
            return assistant
        }
        let taskResult = task?.result?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return taskResult
    }

    var body: some View {
        VStack(spacing: 0) {
            // Filter bar
            HStack(spacing: 8) {
                Text("\(filteredEntries.count) entries")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Toggle("Show Thinking", isOn: $showThinking)
                    Toggle("Show System Events", isOn: $showSystem)
                    Toggle("Show Rate Limits", isOn: $showRateLimit)
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            Divider().opacity(0.15)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !primaryText.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Latest Output")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                            Text(primaryText)
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.blue.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if filteredEntries.isEmpty {
                        Text("No parsed Claude output yet.")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(filteredEntries) { entry in
                            entryCard(entry)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func entryCard(_ entry: ClaudeJSONLTranscript.Entry) -> some View {
        let isExpanded = !entry.isCollapsible || expandedEntries.contains(entry.id)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                // Expand/collapse chevron for collapsible entries
                if entry.isCollapsible {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            if expandedEntries.contains(entry.id) {
                                expandedEntries.remove(entry.id)
                            } else {
                                expandedEntries.insert(entry.id)
                            }
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                    }
                    .buttonStyle(.plain)
                }

                Text(entry.title)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(entryColor(entry.kind))

                if let detail = entry.detail {
                    Text(detail)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(0.6))
                        .lineLimit(1)
                }

                Spacer()
            }

            if isExpanded {
                entryBody(entry)
                    .transition(.opacity)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(entryBackground(entry.kind))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func entryBody(_ entry: ClaudeJSONLTranscript.Entry) -> some View {
        switch entry.kind {
        case .thinking:
            Text(entry.body)
                .font(.system(size: 11, design: .rounded))
                .italic()
                .foregroundStyle(.secondary.opacity(0.7))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .toolUse:
            Text(entry.body)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .prompt:
            Text(entry.body)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.primary.opacity(0.8))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        default:
            Text(entry.body)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func entryColor(_ kind: ClaudeJSONLTranscript.Entry.Kind) -> Color {
        switch kind {
        case .prompt:
            return .indigo
        case .assistant:
            return .blue
        case .thinking:
            return .purple
        case .toolUse:
            return .orange
        case .toolResult:
            return .teal
        case .result(let isError):
            return isError ? .red : .green
        case .system:
            return .secondary
        case .rateLimit:
            return .yellow
        }
    }

    private func entryBackground(_ kind: ClaudeJSONLTranscript.Entry.Kind) -> Color {
        switch kind {
        case .prompt:
            return Color.indigo.opacity(0.06)
        case .assistant:
            return Color.blue.opacity(0.05)
        case .thinking:
            return Color.purple.opacity(0.04)
        case .toolUse:
            return Color.orange.opacity(0.06)
        case .toolResult:
            return Color.teal.opacity(0.05)
        case .result(let isError):
            return isError ? Color.red.opacity(0.08) : Color.green.opacity(0.06)
        case .system:
            return Color.secondary.opacity(0.04)
        case .rateLimit:
            return Color.yellow.opacity(0.05)
        }
    }
}
