import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Main app window with sidebar tabs: Dictate + History + Settings.
struct MainView: View {
    var engine: TranscriptionEngine
    @Binding var apiKey: String
    @Binding var language: String
    @AppStorage("developerModeEnabled") private var developerModeEnabled: Bool = false

    @State private var selectedTab: Tab = .home
    @State private var historyManager = HistoryManager()

    enum Tab: String, CaseIterable {
        case home = "Home"
        case dictate = "Dictate"
        case transcribe = "Transcribe"
        case agents = "Agents"
        case agentHistory = "Agent History"
        case history = "History"
        case logs = "Logs"
        case settings = "Settings"
        case wishlist = "Wishlist"

        var icon: String {
            switch self {
            case .home: return "house.fill"
            case .dictate: return "mic.fill"
            case .transcribe: return "waveform.badge.plus"
            case .agents: return "person.2.fill"
            case .agentHistory: return "bubble.left.and.bubble.right"
            case .history: return "clock.fill"
            case .logs: return "doc.text.magnifyingglass"
            case .settings: return "gear"
            case .wishlist: return "star"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            // Sidebar
            List(visibleTabs, id: \.self, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 140, ideal: 160, max: 200)
        } detail: {
            // Content
            switch selectedTab {
            case .home:
                StatsView(historyManager: historyManager)
            case .dictate:
                DictateView(engine: engine, apiKey: $apiKey, language: $language)
            case .transcribe:
                TranscribeFileView(apiKey: $apiKey, language: $language)
            case .agents:
                AgentsView(engine: engine)
            case .agentHistory:
                AgentHistoryView(engine: engine)
            case .history:
                HistoryView(historyManager: historyManager)
            case .logs:
                LogsView()
            case .settings:
                SettingsView(apiKey: $apiKey, language: $language)
            case .wishlist:
                WishlistView()
            }
        }
        .onAppear {
            AppDelegate.sharedEngine = engine
        }
        .onChange(of: apiKey) { _, newValue in
            SpeakmoreConfig.dictationApiKey = newValue
        }
        .onChange(of: language) { _, newValue in
            SpeakmoreConfig.selectedLanguage = newValue
        }
        .onChange(of: engine.isIdle) { _, isIdle in
            // Refresh history when recording stops
            if isIdle { historyManager.refresh() }
        }
        .onChange(of: developerModeEnabled) { _, enabled in
            if !enabled && selectedTab == .logs {
                selectedTab = .settings
            }
        }
    }

    private var visibleTabs: [Tab] {
        Tab.allCases.filter { developerModeEnabled || $0 != .logs }
    }
}

// MARK: - Dictate Tab (was the old MainView content)

struct DictateView: View {
    var engine: TranscriptionEngine
    @Binding var apiKey: String
    @Binding var language: String
    @AppStorage("polishEnabled") private var polishEnabled: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            transcriptSection
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
                    .shadow(color: engine.isRecording ? .red.opacity(0.5) : .clear, radius: 4)

                Text(statusText)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(.secondary)

                MiniWaveIndicator(
                    level: CGFloat(engine.audioLevel),
                    isActive: engine.isRecording
                )
            }

            Spacer()

            Text(wordCountText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.secondary)

            if let error = engine.errorMessage {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.orange)
                        .lineLimit(1)
                }
            }

            // Polish toggle
            Button {
                polishEnabled.toggle()
                PolishService.isEnabled = polishEnabled
            } label: {
                Image(systemName: polishEnabled ? "sparkles" : "sparkle")
                    .font(.system(size: 12))
                    .foregroundStyle(polishEnabled ? .purple : .secondary.opacity(0.5))
            }
            .buttonStyle(.borderless)
            .help(polishEnabled ? "Disable LLM polish" : "Enable LLM polish")

            // Copy
            Button {
                let text = engine.store.finalText
                if !text.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(engine.store.finalText.isEmpty)
            .help("Copy transcript")

            // Clear
            Button { engine.store.reset() } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(engine.store.fullTranscript.isEmpty)
            .help("Clear transcript")

            // Language picker
            Picker("", selection: $language) {
                Text("Auto-detect").tag("auto")
                Text("English").tag("en")
                Text("Chinese").tag("zh")
                Text("Spanish").tag("es")
                Text("French").tag("fr")
                Text("German").tag("de")
                Text("Japanese").tag("ja")
                Text("Korean").tag("ko")
            }
            .pickerStyle(.menu)
            .frame(width: 130)
            .onChange(of: language) { _, newValue in
                SpeakmoreConfig.selectedLanguage = newValue
            }

            // Start / Stop
            Button {
                SpeakmoreConfig.dictationApiKey = apiKey
                SpeakmoreConfig.selectedLanguage = language
                engine.toggle(apiKey: apiKey, language: language == "auto" ? nil : language)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: engine.isRecording ? "stop.fill" : "mic.fill")
                    Text(engine.isRecording ? "Stop" : "Start")
                        .fontWeight(.semibold)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(engine.isRecording ? .red : .accentColor)
            .controlSize(.regular)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    // MARK: - Waveform (removed — replaced by MiniWaveIndicator in header)

    // MARK: - Transcript

    private var transcriptSection: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if engine.store.committedSegments.isEmpty && engine.store.partialText.isEmpty {
                        if engine.isRecording {
                            Text("Speak now...")
                                .font(.system(size: 15, design: .rounded))
                                .foregroundColor(.secondary.opacity(0.5))
                                .italic()
                        } else {
                            Text("Press Right Command or click Start to begin dictation")
                                .font(.system(size: 15, design: .rounded))
                                .foregroundColor(.secondary.opacity(0.4))
                        }
                    }

                    ForEach(Array(engine.store.committedSegments.enumerated()), id: \.offset) { idx, segment in
                        Text(segment)
                            .font(.system(size: 16, design: .rounded))
                            .foregroundColor(.primary)
                            .textSelection(.enabled)
                            .id("seg-\(idx)")
                    }

                    if !engine.store.partialText.isEmpty {
                        Text(engine.store.partialText)
                            .font(.system(size: 16, design: .rounded))
                            .foregroundColor(.orange)
                            .italic()
                            .id("partial")
                    }

                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 200)
            .onChange(of: engine.store.displayText) { _, _ in
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo("bottom")
                }
            }
        }
    }

    // MARK: - Controls (removed — moved to header)

    // MARK: - Helpers

    private var statusColor: Color {
        switch engine.state {
        case .recording: return .red
        case .connecting: return .orange
        case .polishing: return .purple
        default: return .gray
        }
    }

    private var statusText: String {
        switch engine.state {
        case .recording: return "Recording"
        case .connecting: return "Connecting..."
        case .stopping: return "Stopping..."
        case .polishing: return "Polishing..."
        case .idle: return "Ready"
        }
    }

    private var wordCountText: String {
        let words = engine.store.fullTranscript.split(separator: " ").count
        return "\(words) word\(words == 1 ? "" : "s")"
    }
}
