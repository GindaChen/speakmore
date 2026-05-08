import SwiftUI
import AppKit

/// Browse past agent conversation sessions.
struct AgentHistoryView: View {
    var engine: TranscriptionEngine

    @State private var selectedSessionId: String?

    private var sessionManager: AgentSessionManager {
        engine.agentService.sessionManager
    }

    var body: some View {
        HSplitView {
            // Session list
            sessionList
                .frame(minWidth: 200, maxWidth: 280)

            // Detail panel
            if let id = selectedSessionId,
               let session = sessionManager.load(id) {
                sessionDetail(session)
                    .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 32))
                        .foregroundStyle(.tertiary)
                    Text("Select a conversation")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { sessionManager.refresh() }
    }

    // MARK: - Session List

    private var sessionList: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Agent Sessions")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Spacer()
                Text("\(sessionManager.sessions.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.1))
                    .clipShape(Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if sessionManager.sessions.isEmpty {
                VStack(spacing: 8) {
                    Text("No sessions yet")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.tertiary)
                    Text("Start a conversation\nwith the agent")
                        .font(.system(size: 11))
                        .foregroundStyle(.quaternary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedSessionId) {
                    ForEach(sessionManager.groupedByDay, id: \.0) { day, sessions in
                        Section(day) {
                            ForEach(sessions) { session in
                                sessionRow(session)
                                    .tag(session.id)
                                    .contextMenu {
                                        Button("Copy Conversation") {
                                            sessionManager.copyConversation(session)
                                        }
                                        Button("Resume Session") {
                                            engine.agentService.loadSession(session)
                                        }
                                        Divider()
                                        Button("Delete", role: .destructive) {
                                            if selectedSessionId == session.id {
                                                selectedSessionId = nil
                                            }
                                            sessionManager.delete(session)
                                        }
                                    }
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            }

            Divider()

            // Footer
            HStack {
                Button {
                    sessionManager.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)

                Spacer()

                if !sessionManager.sessions.isEmpty {
                    Button(role: .destructive) {
                        selectedSessionId = nil
                        sessionManager.deleteAll()
                    } label: {
                        Text("Clear All")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.red.opacity(0.7))
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func sessionRow(_ session: AgentSession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(session.personaEmoji)
                    .font(.system(size: 12))
                Text(session.personaName)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                Spacer()
                Text("\(session.turnCount) turn\(session.turnCount == 1 ? "" : "s")")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Text(session.preview)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Text(formatDate(session.date))
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Session Detail

    private func sessionDetail(_ session: AgentSession) -> some View {
        VStack(spacing: 0) {
            // Detail header
            HStack {
                Text(session.personaEmoji)
                    .font(.system(size: 16))
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.personaName)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                    Text("\(session.turnCount) turns · \(formatDate(session.date))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    sessionManager.copyConversation(session)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10))
                        Text("Copy")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.borderless)

                Button {
                    engine.agentService.loadSession(session)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.left")
                            .font(.system(size: 10))
                        Text("Resume")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.12))
                    .clipShape(Capsule())
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            // Chat messages
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(conversationTurns(from: session).enumerated()), id: \.offset) { _, turn in
                        // User message
                        VStack(alignment: .leading, spacing: 4) {
                            Text("You")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(.blue.opacity(0.7))
                            Text(turn.userMessage)
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.blue.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        // Agent response
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(session.personaEmoji) \(session.personaName)")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(.green.opacity(0.7))
                            Text(turn.agentResponse)
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .lineSpacing(3)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.green.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(16)
            }
        }
    }

    // MARK: - Helpers

    private struct ConversationTurn {
        let userMessage: String
        let agentResponse: String
    }

    private func conversationTurns(from session: AgentSession) -> [ConversationTurn] {
        var turns: [ConversationTurn] = []
        var i = 0
        while i + 1 < session.messages.count {
            if session.messages[i]["role"] == "user",
               session.messages[i + 1]["role"] == "assistant" {
                turns.append(ConversationTurn(
                    userMessage: session.messages[i]["content"] ?? "",
                    agentResponse: session.messages[i + 1]["content"] ?? ""
                ))
            }
            i += 2
        }
        return turns
    }

    private func formatDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f.string(from: date)
    }
}
