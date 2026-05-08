import SwiftUI
import AppKit

/// History tab — shows past dictation sessions.
/// Each cell: polished text (primary), original (dimmed), expand to see LLM log.
struct HistoryView: View {
    var historyManager: HistoryManager
    @State private var showCancelled: Bool = true
    @State private var showConvertAllConfirm = false
    @State private var showDeleteAllConfirm = false
    @State private var isBatchConverting = false
    @State private var batchProgress: (done: Int, total: Int) = (0, 0)

    /// Filtered sessions based on showCancelled toggle
    private var filteredGroupedByDay: [(String, [DictationSession])] {
        if showCancelled {
            return historyManager.groupedByDay
        }
        return historyManager.groupedByDay.compactMap { day, sessions in
            let filtered = sessions.filter { !$0.isCancelled }
            return filtered.isEmpty ? nil : (day, filtered)
        }
    }

    var body: some View {
        ZStack {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("History")
                    .font(.system(size: 22, weight: .bold, design: .rounded))

                Spacer()

                Button {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: DataDirectory.recordings)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .help("Open recordings folder")

                Button {
                    historyManager.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .help("Refresh")

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showCancelled.toggle() }
                } label: {
                    Image(systemName: showCancelled
                        ? "line.3.horizontal.decrease.circle"
                        : "line.3.horizontal.decrease.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(showCancelled ? .secondary : .orange)
                }
                .buttonStyle(.borderless)
                .help(showCancelled ? "Hide cancelled" : "Show cancelled")

                Menu {
                    let rawCount = historyManager.rawOnlySessions.count
                    Button {
                        showConvertAllConfirm = true
                    } label: {
                        Label("Convert all .raw → .wav (\(rawCount))", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(rawCount == 0)

                    Divider()

                    Button(role: .destructive) {
                        showDeleteAllConfirm = true
                    } label: {
                        Label("Delete all sessions", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13))
                }
                .menuStyle(.borderlessButton)
                .frame(width: 20)
                .help("Actions")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            // Session list
            if filteredGroupedByDay.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary.opacity(0.4))
                    Text(showCancelled ? "No dictations yet" : "No active dictations")
                        .font(.system(size: 15, design: .rounded))
                        .foregroundColor(.secondary.opacity(0.6))
                    if !showCancelled && !historyManager.sessions.isEmpty {
                        Button("Show cancelled") { showCancelled = true }
                            .font(.system(size: 12, design: .rounded))
                    } else {
                        Text("Press Right Cmd to start dictating")
                            .font(.system(size: 12, design: .rounded))
                            .foregroundColor(.secondary.opacity(0.4))
                    }
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filteredGroupedByDay, id: \.0) { day, sessions in
                            Text(day)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 20)
                                .padding(.top, 16)
                                .padding(.bottom, 6)

                            ForEach(sessions) { session in
                                SessionCell(
                                    session: session,
                                    historyManager: historyManager
                                )
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            historyManager.refresh()
            UserDefaults.standard.set(500, forKey: "NSInitialToolTipDelay")
        }

        // Batch conversion progress overlay
        if isBatchConverting {
            VStack(spacing: 12) {
                ProgressView()
                    .scaleEffect(1.2)
                Text("Converting \(batchProgress.done)/\(batchProgress.total)…")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
            }
            .frame(width: 200, height: 100)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
        } // ZStack
        .alert("Convert all .raw to .wav?", isPresented: $showConvertAllConfirm) {
            Button("Convert \(historyManager.rawOnlySessions.count) files") {
                isBatchConverting = true
                batchProgress = (0, historyManager.rawOnlySessions.count)
                historyManager.ensureAllWav(
                    onProgress: { done, total in
                        batchProgress = (done, total)
                    },
                    completion: {
                        isBatchConverting = false
                    }
                )
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will convert \(historyManager.rawOnlySessions.count) raw PCM recordings into playable WAV files. This is fast and safe — no data is deleted.")
        }
        .alert("Delete all sessions?", isPresented: $showDeleteAllConfirm) {
            Button("Delete all", role: .destructive) {
                historyManager.deleteAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently delete all \(historyManager.sessions.count) dictation sessions and their audio files.")
        }
    }
}

// MARK: - Session Cell

struct SessionCell: View {
    let session: DictationSession
    var historyManager: HistoryManager

    @State private var isExpanded = false
    @State private var isHovered = false
    @State private var isPolishing = false
    @State private var isTranscribing = false
    @State private var isConverting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Compact cell
            VStack(alignment: .leading, spacing: 6) {
                // Top bar
                HStack(spacing: 8) {
                    Text(timeString)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)

                    if let dur = session.duration {
                        Label(dur, systemImage: "waveform")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }

                    Label("\(session.wordCount)w", systemImage: "text.word.spacing")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    if session.polishedText != nil {
                        Text("✨")
                            .font(.system(size: 10))
                    }

                    if session.isCancelled {
                        Text("Cancelled")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }

                    Spacer()

                    if isHovered { actionButtons }
                }

                // Polished text (or original if no polish)
                if let polished = session.polishedText {
                    Text(polished)
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(isExpanded ? nil : 3)
                        .textSelection(.enabled)
                } else {
                    Text(session.transcript)
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(session.isCancelled ? .secondary : .primary)
                        .lineLimit(isExpanded ? nil : 3)
                        .textSelection(.enabled)
                }

                // Original transcript (dimmed, only if polished exists)
                if session.polishedText != nil {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "text.quote")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary.opacity(0.5))
                            .padding(.top, 2)
                        Text(session.transcript)
                            .font(.system(size: 12, design: .rounded))
                            .foregroundColor(.secondary.opacity(0.8))
                            .lineLimit(isExpanded ? nil : 2)
                            .textSelection(.enabled)
                    }

                    // HStack(alignment: .top, spacing: 4) {
                    //     Image(systemName: "text.quote")
                    //         .font(.system(size: 9))
                    //         .foregroundColor(.secondary.opacity(0.5))
                    //         .padding(.top, 2)
                    //     Text(session.transcript)
                    //         .font(.system(size: 11, design: .rounded))
                    //         .foregroundColor(.secondary.opacity(0.6))
                    //         .lineLimit(isExpanded ? nil : 2)
                    //         .textSelection(.enabled)
                    // }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(isHovered ? Color(NSColor.controlBackgroundColor) : Color.clear)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { isExpanded.toggle() } }

            // Expanded: LLM log shown inline
            if isExpanded, let log = session.logText {
                Text(log)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary.opacity(0.7))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color(NSColor.textBackgroundColor).opacity(0.3))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }

            Divider().padding(.leading, 20)
        }
    }

    // MARK: - Actions

    private var actionButtons: some View {
        HStack(spacing: 4) {
            if session.polishedText != nil {
                // Two copy buttons when polished text exists
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.polishedText!, forType: .string)
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "doc.on.doc").font(.system(size: 11))
                        Text("✨").font(.system(size: 9))
                    }
                }
                .buttonStyle(.borderless).help("Copy polished")

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.transcript, forType: .string)
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "doc.on.doc").font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .buttonStyle(.borderless).help("Copy original")
            } else {
                // Single copy button when no polished text
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.transcript, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 11))
                }
                .buttonStyle(.borderless).help("Copy text")
            }

            if session.hasAudio {
                Button {
                    print("[HistoryView] Play tapped for \(session.id) — wavPath=\(session.wavPath ?? "nil"), rawPath=\(session.rawPath ?? "nil")")
                    if let wav = session.wavPath {
                        print("[HistoryView] Opening WAV directly: \(wav)")
                        NSWorkspace.shared.open(URL(fileURLWithPath: wav))
                    } else {
                        print("[HistoryView] No WAV — calling ensureWav to convert .raw")
                        isConverting = true
                        historyManager.ensureWav(for: session) { wavPath in
                            isConverting = false
                            if let wavPath = wavPath {
                                print("[HistoryView] ensureWav completed — opening \(wavPath)")
                                NSWorkspace.shared.open(URL(fileURLWithPath: wavPath))
                                historyManager.refresh()
                            } else {
                                print("[HistoryView] ensureWav returned nil — conversion failed")
                            }
                        }
                    }
                } label: {
                    Image(systemName: "play.circle").font(.system(size: 11))
                }
                .buttonStyle(.borderless).help(session.wavPath != nil ? "Play audio" : "Convert & play audio")
                .disabled(isConverting)
            }

            // Convert to WAV button (only for raw-only sessions)
            if session.rawPath != nil && session.wavPath == nil {
                Button {
                    isConverting = true
                    print("[HistoryView] Convert tapped for \(session.id)")
                    historyManager.ensureWav(for: session) { wavPath in
                        isConverting = false
                        if wavPath != nil {
                            print("[HistoryView] Conversion done — refreshing")
                            historyManager.refresh()
                        } else {
                            print("[HistoryView] Conversion failed")
                        }
                    }
                } label: {
                    if isConverting {
                        ProgressView().scaleEffect(0.5).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 11)).foregroundColor(.green)
                    }
                }
                .buttonStyle(.borderless)
                .help("Convert .raw to .wav")
                .disabled(isConverting)
            }

            // Re-transcribe button
            if session.hasAudio {
                Button {
                    isTranscribing = true
                    let apiKey = SpeakmoreConfig.dictationApiKey
                    let lang = UserDefaults.standard.string(forKey: "language")
                    let language = (lang == nil || lang == "auto") ? nil : lang
                    historyManager.retranscribe(session, apiKey: apiKey, language: language) { _ in
                        isTranscribing = false
                    }
                } label: {
                    if isTranscribing {
                        ProgressView().scaleEffect(0.5).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "mic.badge.plus").font(.system(size: 11)).foregroundColor(.blue)
                    }
                }
                .buttonStyle(.borderless)
                .help("Re-transcribe audio")
                .disabled(isTranscribing)
            }

            Button {
                isPolishing = true
                historyManager.repolish(session, templateManager: TemplateManager()) {
                    isPolishing = false
                }
            } label: {
                if isPolishing {
                    ProgressView().scaleEffect(0.5).frame(width: 14, height: 14)
                } else {
                    Image(systemName: "sparkles").font(.system(size: 11)).foregroundColor(.purple)
                }
            }
            .buttonStyle(.borderless)
            .help(session.polishedText != nil ? "Re-polish" : "Polish")
            .disabled(isPolishing)

            Button {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: session.folderPath)
            } label: {
                Image(systemName: "folder").font(.system(size: 11))
            }
            .buttonStyle(.borderless).help("Open folder")

            Button {
                historyManager.delete(session)
            } label: {
                Image(systemName: "trash").font(.system(size: 11)).foregroundColor(.red.opacity(0.6))
            }
            .buttonStyle(.borderless).help("Delete")
        }
    }

    private var timeString: String {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f.string(from: session.date)
    }
}
