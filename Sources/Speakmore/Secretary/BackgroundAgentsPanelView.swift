import Foundation
import SwiftUI
import AppKit

struct BackgroundAgentsPanelView: View {
    var engine: TranscriptionEngine

    private var secretary: SecretaryService {
        engine.secretaryService
    }

    private var agents: [AgentRunRecord] {
        secretary.agentRuns.sorted {
            if $0.status == $1.status {
                return $0.startedAt > $1.startedAt
            }
            if $0.status == .running { return true }
            if $1.status == .running { return false }
            return $0.startedAt > $1.startedAt
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if agents.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(agents) { agent in
                            agentRow(agent)
                        }
                    }
                    .padding(12)
                }
            }
        }
        .frame(minWidth: 10, maxWidth: .infinity, minHeight: 10, maxHeight: .infinity)
        .background(.ultraThinMaterial)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(agents.contains(where: { $0.status == .running }) ? Color.blue : Color.gray)
                .frame(width: 8, height: 8)
            Text("Workers")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
            
            // Claude Demo Key
            // Button {
            //     secretary.runTmuxClaudeDemo()
            // } label: {
            //     Text("Claude Demo")
            //         .font(.system(size: 9, weight: .medium, design: .rounded))
            //         .foregroundStyle(.orange)
            //         .padding(.horizontal, 6)
            //         .padding(.vertical, 2)
            //         .background(Color.orange.opacity(0.08))
            //         .clipShape(Capsule())
            // }
            // .buttonStyle(.plain)
            Spacer()
            Text("\(agents.count)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.1))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "person.2.slash")
                .font(.system(size: 26))
                .foregroundStyle(.secondary.opacity(0.45))
            Text("No background agents")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Text("Run a secretary task to watch a worker here.")
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func agentRow(_ agent: AgentRunRecord) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                NotificationCenter.default.post(
                    name: .openSecretaryTaskPanel,
                    object: nil,
                    userInfo: ["taskId": agent.ownerId]
                )
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: statusIcon(agent.status))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(statusColor(agent.status))
                        .frame(width: 14)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(agent.title)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(2)

                        Text(agent.id.prefix(8))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.secondary)

                        if let task = secretary.tasks.first(where: { $0.id == agent.ownerId }),
                           let result = task.result?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !result.isEmpty {
                            Text(result)
                                .font(.system(size: 10, design: .rounded))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }

                    Spacer()
                }
            }
            .buttonStyle(.plain)

            VStack(spacing: 6) {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([agent.logURL, agent.claudeLogURL])
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("Reveal worker files")

                Button {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: agent.logURL.deletingLastPathComponent().path)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("Open worker folder")
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func statusIcon(_ status: SecretaryTask.TaskStatus) -> String {
        switch status {
        case .pending:
            return "circle"
        case .running:
            return "arrow.triangle.2.circlepath"
        case .done:
            return "checkmark.circle.fill"
        case .failed:
            return "exclamationmark.triangle.fill"
        }
    }

    private func statusColor(_ status: SecretaryTask.TaskStatus) -> Color {
        switch status {
        case .pending:
            return .secondary
        case .running:
            return .blue
        case .done:
            return .green
        case .failed:
            return .orange
        }
    }
}
