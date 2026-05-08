import Foundation
import SwiftUI

/// Floating secretary panel shown alongside the main panel in Secretary Mode.
/// Shows: task queue, master agent status, sub-agent list.
struct SecretaryPanelView: View {
    var engine: TranscriptionEngine
    @State private var isShowingErrorDetails = false
    @State private var isShowingPlanningPrompt = false
    @State private var isShowingPlanningOutput = false
    @State private var newTaskTitle = ""
    @State private var isAddingTask = false
    @State private var editingTaskId: String?
    @State private var editingTaskTitle: String = ""
    @State private var hoveredTaskId: String?
    @State private var reorderingTaskId: String?
    @State private var selectedTaskIndex: Int?
    @FocusState private var isNewTaskFieldFocused: Bool
    @AppStorage("secretary_showActivitySection") private var showActivitySection = false
    @AppStorage("panelDarkness") private var panelDarkness: Double = 0.55
    @AppStorage("panelBlur") private var panelBlur: Double = 0.6

    private var secretary: SecretaryService {
        engine.secretaryService
    }

    var body: some View {
        VStack(spacing: 0) {
            
            // // Header
            // VStack(alignment: .leading, spacing: 8) {
            //     HStack(spacing: 6) {
            //         Circle()
            //             .fill(secretary.isListening ? Color.green : Color.gray)
            //             .frame(width: 8, height: 8)
            //             .shadow(color: secretary.isListening ? .green.opacity(0.5) : .clear, radius: 3)
            //         Text("🤖 Secretary")
            //             .font(.system(size: 12, weight: .semibold, design: .rounded))
            //         Spacer()
            //         Text(secretary.agentState.rawValue)
            //             .font(.system(size: 10, weight: .medium, design: .monospaced))
            //             .foregroundStyle(stateColor)
            //             .padding(.horizontal, 6)
            //             .padding(.vertical, 2)
            //             .background(stateColor.opacity(0.1))
            //             .clipShape(Capsule())
            //     }

            //     Text(secretary.runtimeDescription)
            //         .font(.system(size: 9, design: .rounded))
            //         .foregroundStyle(.secondary)

            //     compactIntentSection
            // }
            // .padding(.horizontal, 12)
            // .padding(.vertical, 8)

            // Divider()

            // Pinned header
            tasksHeader
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)

            Divider().opacity(0.3)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Task list
                    taskListContent

                    if showActivitySection {
                        // Activity of Agent Tom
                        activitySection
                        
                        // Agent Status
                        if secretary.agentState == .planning || !secretary.lastPlanningPrompt.isEmpty {
                            agentStatusSection

                            if !secretary.agentRuns.isEmpty {
                                Divider().opacity(0.3).padding(.vertical, 4)
                                agentRunsSection
                            }
                        }
                    }


                }
                .padding(12)
            }

            // Divider()

            // Footer controls
            // footerBar
        }
        .frame(minWidth: 10, maxWidth: .infinity)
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
        .overlay(alignment: .top) {
            if let errorMessage = currentErrorMessage {
                floatingErrorOverlay(errorMessage)
                    .padding(.top, 42)
                    .padding(.horizontal, 12)
                    .zIndex(10)
            }
        }
    }

    // MARK: - Background Agents

    private var agentRunsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Background Agents")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)

            if secretary.agentRuns.isEmpty {
                Text("No agents running")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            } else {
                ForEach(secretary.agentRuns) { agent in
                    agentRow(agent)
                }
            }
        }
    }

    private func agentRow(_ agent: AgentRunRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                // Status
                Text(agentStatusIcon(agent.status))
                    .font(.system(size: 11))

                Text(agent.id.prefix(8))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)

                Text(agent.title)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                // Open log in Finder
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([agent.logURL])
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Show log in Finder")
            }

            if !agent.lastLines.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(agent.lastLines.prefix(3), id: \.self) { line in
                        Text(line)
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(8)
        .background(agentBackground(agent.status))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func agentStatusIcon(_ status: SecretaryTask.TaskStatus) -> String {
        switch status {
        case .pending: return "☐"
        case .running: return "⚙️"
        case .done:    return "✅"
        case .failed:  return "❌"
        }
    }

    private func agentBackground(_ status: SecretaryTask.TaskStatus) -> Color {
        switch status {
        case .running: return Color.blue.opacity(0.06)
        case .done:    return Color.green.opacity(0.04)
        case .failed:  return Color.red.opacity(0.06)
        default:       return Color.gray.opacity(0.04)
        }
    }

    // MARK: - Task Queue

    private var tasksHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Tasks")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                

                if !secretary.tasks.isEmpty {
                    Text("\(secretary.tasks.count)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.1))
                        .clipShape(Capsule())
                }
                
                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isAddingTask.toggle()
                        if !isAddingTask { newTaskTitle = "" }
                    }
                    if isAddingTask {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            isNewTaskFieldFocused = true
                        }
                    }
                } label: {
                    Image(systemName: isAddingTask ? "xmark" : "plus")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.blue.opacity(0.7))
                }
                .buttonStyle(.borderless)
                .help("Add task")


                // Clear
                if !secretary.tasks.isEmpty {
                    Button {
                        secretary.clearTasks()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10))
                            .foregroundStyle(.red.opacity(0.5))
                    }
                    .buttonStyle(.borderless)
                }
                
                // Settings menu
                Menu {
                    Toggle("Show Activity", isOn: $showActivitySection)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            if isAddingTask {
                HStack(spacing: 6) {
                    TextField("Task title…", text: $newTaskTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .focused($isNewTaskFieldFocused)
                        .onSubmit {
                            commitNewTask()
                        }
                    Button {
                        commitNewTask()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.blue.opacity(newTaskTitle.trimmingCharacters(in: .whitespaces).isEmpty ? 0.3 : 0.8))
                    }
                    .buttonStyle(.borderless)
                    .disabled(newTaskTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var taskListContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            if secretary.tasks.isEmpty && !isAddingTask {
                HStack {
                    Spacer()
                    VStack(spacing: 4) {
                        Text("No tasks yet")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(.tertiary)
                        Text("Tap + or say \"Agent Tom\"")
                            .font(.system(size: 9))
                            .foregroundStyle(.quaternary)
                    }
                    Spacer()
                }
                .padding(.vertical, 8)
            } else {
                ForEach(Array(secretary.tasks.enumerated()), id: \.element.id) { index, task in
                    taskRow(task)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(selectedTaskIndex == index ? Color.accentColor.opacity(0.12) : Color.clear)
                        )
                        .id(index)
                }
            }
        }
        .onKeyPress(.upArrow) {
            moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.return) {
            if let idx = selectedTaskIndex, idx < secretary.tasks.count {
                let task = secretary.tasks[idx]
                NotificationCenter.default.post(
                    name: .openSecretaryTaskPanel,
                    object: nil,
                    userInfo: ["taskId": task.id]
                )
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.escape) {
            selectedTaskIndex = nil
            return .handled
        }
    }

    private func moveSelection(by delta: Int) {
        let count = secretary.tasks.count
        guard count > 0 else { return }
        if let current = selectedTaskIndex {
            selectedTaskIndex = max(0, min(count - 1, current + delta))
        } else {
            selectedTaskIndex = delta > 0 ? 0 : count - 1
        }
    }

    private func commitNewTask() {
        let title = newTaskTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        secretary.addTask(title: title)
        newTaskTitle = ""
        withAnimation(.easeInOut(duration: 0.15)) {
            isAddingTask = false
        }
    }

    private func taskRow(_ task: SecretaryTask) -> some View {
        let isEditing = editingTaskId == task.id
        let isHovered = hoveredTaskId == task.id
        let isDone = task.status == .done
        let isReordering = reorderingTaskId == task.id
        let taskIndex = secretary.tasks.firstIndex(where: { $0.id == task.id })

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                // // Grip / reorder controls
                // if isReordering, let idx = taskIndex {
                //     VStack(spacing: 0) {
                //         Button {
                //             withAnimation(.easeInOut(duration: 0.15)) {
                //                 secretary.moveTask(from: IndexSet(integer: idx), to: idx - 1)
                //             }
                //         } label: {
                //             Image(systemName: "chevron.up")
                //                 .font(.system(size: 8, weight: .bold))
                //                 .foregroundStyle(.blue)
                //         }
                //         .buttonStyle(.borderless)
                //         .disabled(idx == 0)
                //         .opacity(idx == 0 ? 0.3 : 1)

                //         Button {
                //             withAnimation(.easeInOut(duration: 0.15)) {
                //                 secretary.moveTask(from: IndexSet(integer: idx), to: idx + 2)
                //             }
                //         } label: {
                //             Image(systemName: "chevron.down")
                //                 .font(.system(size: 8, weight: .bold))
                //                 .foregroundStyle(.blue)
                //         }
                //         .buttonStyle(.borderless)
                //         .disabled(idx >= secretary.tasks.count - 1)
                //         .opacity(idx >= secretary.tasks.count - 1 ? 0.3 : 1)
                //     }
                //     .frame(width: 14)
                // } else if isHovered && !isEditing {
                //     Button {
                //         withAnimation(.easeInOut(duration: 0.1)) {
                //             reorderingTaskId = task.id
                //         }
                //     } label: {
                //         Image(systemName: "line.3.horizontal")
                //             .font(.system(size: 9, weight: .semibold))
                //             .foregroundStyle(.secondary.opacity(0.5))
                //     }
                //     .buttonStyle(.borderless)
                //     .help("Reorder")
                //     .frame(width: 14)
                // }

                // Checkbox toggle
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        secretary.toggleTaskStatus(task.id)
                    }
                } label: {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13))
                        .foregroundStyle(isDone ? .green : .secondary.opacity(0.6))
                }
                .buttonStyle(.borderless)
                .help(isDone ? "Mark as pending" : "Mark as done")

                // Title: inline edit or display
                if isEditing {
                    TextField("Title", text: $editingTaskTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .onSubmit {
                            commitEditTask(task.id)
                        }
                        .onExitCommand {
                            editingTaskId = nil
                        }
                } else {
                    Text(task.title)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .strikethrough(isDone, color: .secondary)
                        .foregroundStyle(isDone ? .secondary : .primary)
                        .lineLimit(2)
                        .onTapGesture(count: 2) {
                            beginEditTask(task)
                        }
                        .onTapGesture(count: 1) {
                            NotificationCenter.default.post(
                                name: .openSecretaryTaskPanel,
                                object: nil,
                                userInfo: ["taskId": task.id]
                            )
                        }
                }

                Spacer()

                // Hover actions
                if isHovered && !isEditing {
                    // Delete
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            secretary.deleteTask(task.id)
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.6))
                    }
                    .buttonStyle(.borderless)
                    .help("Delete task")
                }

                // Detail panel
                Button {
                    NotificationCenter.default.post(
                        name: .openSecretaryTaskPanel,
                        object: nil,
                        userInfo: ["taskId": task.id]
                    )
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)

                // Run button for pending tasks
                if task.status == .pending {
                    Button {
                        secretary.executeTask(task.id)
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.blue.opacity(0.7))
                    }
                    .buttonStyle(.borderless)
                }

                // Grip / reorder controls
                if isReordering, let idx = taskIndex {
                    VStack(spacing: 0) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                secretary.moveTask(from: IndexSet(integer: idx), to: idx - 1)
                            }
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.blue)
                        }
                        .buttonStyle(.borderless)
                        .disabled(idx == 0)
                        .opacity(idx == 0 ? 0.3 : 1)

                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                secretary.moveTask(from: IndexSet(integer: idx), to: idx + 2)
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.blue)
                        }
                        .buttonStyle(.borderless)
                        .disabled(idx >= secretary.tasks.count - 1)
                        .opacity(idx >= secretary.tasks.count - 1 ? 0.3 : 1)
                    }
                    .frame(width: 14)
                } else if isHovered && !isEditing {
                    Button {
                        withAnimation(.easeInOut(duration: 0.1)) {
                            reorderingTaskId = task.id
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.5))
                    }
                    .buttonStyle(.borderless)
                    .help("Reorder")
                    .frame(width: 14)
                }
            }
            if let result = task.result, !result.isEmpty {
                Text(result.prefix(120) + (result.count > 120 ? "…" : ""))
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
        }
        .padding(8)
        .background(taskBackground(task.status))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(RoundedRectangle(cornerRadius: 6))
        .onHover { hovering in
            hoveredTaskId = hovering ? task.id : nil
            if !hovering && reorderingTaskId == task.id {
                reorderingTaskId = nil
            }
        }
        .contextMenu {
            Button("Edit Title") { beginEditTask(task) }
            Button(isDone ? "Mark Pending" : "Mark Done") {
                secretary.toggleTaskStatus(task.id)
            }
            Divider()
            if let idx = secretary.tasks.firstIndex(where: { $0.id == task.id }) {
                if idx > 0 {
                    Button("Move Up") {
                        withAnimation { secretary.moveTask(from: IndexSet(integer: idx), to: idx - 1) }
                    }
                }
                if idx < secretary.tasks.count - 1 {
                    Button("Move Down") {
                        withAnimation { secretary.moveTask(from: IndexSet(integer: idx), to: idx + 2) }
                    }
                }
            }
            Divider()
            if task.status == .pending {
                Button("Run Task") { secretary.executeTask(task.id) }
            }
            Button("Open Detail") {
                NotificationCenter.default.post(
                    name: .openSecretaryTaskPanel,
                    object: nil,
                    userInfo: ["taskId": task.id]
                )
            }
            Button("Copy Title") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(task.title, forType: .string)
            }
            Divider()
            Button("Delete", role: .destructive) {
                withAnimation { secretary.deleteTask(task.id) }
            }
        }
    }

    private func beginEditTask(_ task: SecretaryTask) {
        editingTaskTitle = task.title
        editingTaskId = task.id
    }

    private func commitEditTask(_ taskId: String) {
        let trimmed = editingTaskTitle.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            secretary.updateTaskTitle(taskId, newTitle: trimmed)
        }
        editingTaskId = nil
    }

    private func taskBackground(_ status: SecretaryTask.TaskStatus) -> Color {
        switch status {
        case .pending: return Color.yellow.opacity(0.05)
        case .running: return Color.blue.opacity(0.05)
        case .done: return Color.green.opacity(0.05)
        case .failed: return Color.red.opacity(0.05)
        }
    }

    // MARK: - Agent Status

    private var agentStatusSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            

            HStack(spacing: 6) {
                Text("Agent Status")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                
                Spacer()

                if secretary.agentState == .planning {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: planningStatusIcon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(planningStatusColor)
                }

                Text(planningStatusText)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(planningStatusColor)
                    .italic(secretary.agentState == .planning)
            }

            if !secretary.lastPlanningPrompt.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isShowingPlanningPrompt.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "text.alignleft")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Planning Prompt")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                        Spacer()
                        Image(systemName: isShowingPlanningPrompt ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purple.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.purple.opacity(0.18), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                if isShowingPlanningPrompt {
                    ScrollView {
                        Text(secretary.lastPlanningPrompt)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                    .padding(8)
                    .background(Color.secondary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            if !secretary.planningOutput.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isShowingPlanningOutput.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.plaintext")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Planning Output")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                        Spacer()
                        Text(planningOutputSummary)
                            .font(.system(size: 9, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: isShowingPlanningOutput ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purple.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.purple.opacity(0.18), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                if isShowingPlanningOutput {
                    ScrollView {
                        Text(secretary.planningOutput)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 220)
                    .padding(8)
                    .background(Color.secondary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(8)
        .background(Color.purple.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var planningStatusText: String {
        if secretary.agentState == .planning {
            return "Planning..."
        }
        if secretary.planningOutput.hasPrefix("Error:") {
            return "Planning failed"
        }
        if !secretary.planningOutput.isEmpty {
            return "Plan complete"
        }
        return "Plan idle"
    }

    private var planningStatusIcon: String {
        if secretary.planningOutput.hasPrefix("Error:") {
            return "exclamationmark.triangle.fill"
        }
        if !secretary.planningOutput.isEmpty {
            return "checkmark.circle.fill"
        }
        return "pause.circle.fill"
    }

    private var planningStatusColor: Color {
        if secretary.agentState == .planning {
            return .secondary
        }
        if secretary.planningOutput.hasPrefix("Error:") {
            return .orange
        }
        if !secretary.planningOutput.isEmpty {
            return .green
        }
        return .secondary
    }

    private var planningOutputSummary: String {
        let trimmed = secretary.planningOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "empty" }
        return String(trimmed.prefix(60))
    }

    // MARK: - Activity

    private var compactIntentSection: some View {
        HStack(spacing: 6) {
            Text(secretary.lastIntentDecision.addressed ? "Addressed" : "Ambient")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(secretary.lastIntentDecision.addressed ? .blue : .secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background((secretary.lastIntentDecision.addressed ? Color.blue : Color.secondary).opacity(0.08))
                .clipShape(Capsule())

            Text(secretary.lastIntentDecision.readyToAct ? "Ready" : "Waiting")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(secretary.lastIntentDecision.readyToAct ? .green : .orange)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background((secretary.lastIntentDecision.readyToAct ? Color.green : Color.orange).opacity(0.08))
                .clipShape(Capsule())

            Text(secretary.lastIntentDecision.reason)
                .font(.system(size: 10, design: .rounded))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Spacer()

            Text(String(format: "%.2f", secretary.lastIntentDecision.confidence))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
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

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tom")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                if !secretary.tasks.isEmpty {
                    Text("\(secretary.tasks.count) task\(secretary.tasks.count == 1 ? "" : "s")")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            if !secretary.lastAddressedText.isEmpty {
                conversationBubble(
                    speaker: "You",
                    text: secretary.lastAddressedText,
                    accent: .blue,
                    background: Color.blue.opacity(0.05)
                )
            }

            if !tomStatusMessage.isEmpty {
                conversationBubble(
                    speaker: "Tom",
                    text: tomStatusMessage,
                    accent: .purple,
                    background: Color.purple.opacity(0.05)
                )
            } else {
                Text("Tom is idle. Direct requests and planning state will show here.")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .italic()
                    .padding(.vertical, 2)
            }
        }
    }

    private func conversationBubble(
        speaker: String,
        text: String,
        accent: Color,
        background: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(speaker)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(accent)

            Text(text)
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(5)
                .textSelection(.enabled)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var tomStatusMessage: String {
        if !secretary.lastUnderstanding.isEmpty {
            return secretary.lastUnderstanding
        }
        if !secretary.planningOutput.isEmpty {
            return secretary.planningOutput
        }
        if let failedTask = secretary.tasks.first(where: { $0.status == .failed }),
           let result = failedTask.result,
           !result.isEmpty {
            return result
        }
        if secretary.awaitingExplicitCommit {
            return "Listening in the background. Press Right Shift to commit this context."
        }
        if secretary.lastIntentDecision.addressed {
            return secretary.lastIntentDecision.readyToAct
                ? "I have enough detail to plan."
                : "I heard you, but I am waiting for more detail."
        }
        return ""
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {

            // Execute all
            if secretary.tasks.contains(where: { $0.status == .pending }) {
                Button {
                    secretary.executeAllPending()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9))
                        Text("Run All")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                    }
                    .foregroundStyle(.green.opacity(0.7))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.08))
                    .clipShape(Capsule())
                }
                .buttonStyle(.borderless)
            }

            Spacer()

            // Settings menu
            Menu {
                Toggle("Show Activity", isOn: $showActivitySection)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Clear
            if !secretary.tasks.isEmpty {
                Button {
                    secretary.clearTasks()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .foregroundStyle(.red.opacity(0.5))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - Helpers

    private var stateColor: Color {
        switch secretary.agentState {
        case .idle: return .gray
        case .listening: return .green
        case .planning: return .purple
        case .executing: return .blue
        }
    }

    private var currentErrorMessage: String? {
        let trimmed = engine.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
