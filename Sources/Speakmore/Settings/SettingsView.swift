import SwiftUI
import AppKit
import KeyboardShortcuts
import AVFoundation

/// Settings tab in the sidebar — API key, language, ElevenLabs STT knobs, Polish.
struct SettingsView: View {
    @Binding var apiKey: String
    @Binding var language: String
    @State private var showApiKey = false
    @State private var copied = false
    @State private var saved = false

    // Permission status
    @State private var micPermission: PermissionStatus = .unknown
    @State private var accessibilityPermission: PermissionStatus = .unknown
    @State private var screenRecordingPermission: PermissionStatus = .unknown

    // STT Provider selection
    @AppStorage("sttProvider") private var sttProviderRaw: String = STTProviderType.elevenLabs.rawValue
    private var sttProvider: STTProviderType {
        get { STTProviderType(rawValue: sttProviderRaw) ?? .elevenLabs }
        set { sttProviderRaw = newValue.rawValue }
    }

    // ElevenLabs STT knobs (persisted via UserDefaults)
    @AppStorage("vadSilenceThreshold") private var vadSilenceThreshold: Double = 2.0
    @AppStorage("vadThreshold") private var vadThreshold: Double = 0.40
    @AppStorage("minSpeechDuration") private var minSpeechDuration: Double = 100

    // OpenAI-compatible settings
    @AppStorage("openaiEndpoint") private var openaiEndpoint: String = "https://api.openai.com/v1/audio/transcriptions"
    @AppStorage("openaiModel") private var openaiModel: String = "whisper-1"

    // Polish (persisted via UserDefaults)
    @AppStorage("polishEnabled") private var polishEnabled: Bool = false

    // Agent / Secretary settings
    @AppStorage("claudeApiKey") private var claudeApiKey: String = ""
    @AppStorage("claudeModel") private var claudeModel: String = "claude-sonnet-4-5"
    @AppStorage("claudeCodeExecutablePath") private var claudeCodeExecutablePath: String = ""
    @AppStorage("agentSystemPrompt") private var agentSystemPrompt: String = ""
    @AppStorage("agentWakeWords") private var agentWakeWordsRaw: String = "Agent Tom,Hey Tom,Tom,"
    @AppStorage("wakeIntentThreshold") private var wakeIntentThreshold: Double = 0.6
    @State private var claudeKeySaved = false
    @AppStorage("planningProvider") private var planningProvider: String = "anthropic"
    @AppStorage("planningEndpoint") private var planningEndpoint: String = "https://api.openai.com/v1"
    @AppStorage("planningApiKey") private var planningApiKey: String = ""
    @AppStorage("planningModel") private var planningModel: String = "meta-llama/Meta-Llama-3.1-70B-Instruct"
    @AppStorage("planningTimeout") private var planningTimeout: Double = 120
    @State private var planningKeySaved = false
    // Polish — OpenAI-compatible provider config.
    // `polishProvider` selects the preset (openai/anthropic/deepinfra/custom);
    // `polishBaseURL` and `polishModel` are user-overridable. `polishApiKey` is
    // stored per-provider so switching presets doesn't blow away your other keys.
    @AppStorage("polishProvider") private var polishProviderRaw: String = PolishProvider.openai.rawValue
    @AppStorage("polishBaseURL") private var polishBaseURL: String = PolishProvider.openai.defaultBaseURL
    @AppStorage("polishModel") private var polishModel: String = PolishCatalog.defaultModel(for: .openai)
    @AppStorage("polishApiKey_openai") private var polishApiKeyOpenAI: String = ""
    @AppStorage("polishApiKey_anthropic") private var polishApiKeyAnthropic: String = ""
    @AppStorage("polishApiKey_deepinfra") private var polishApiKeyDeepInfra: String = ""
    @AppStorage("polishApiKey_custom") private var polishApiKeyCustom: String = ""
    // Legacy key — preserved so old installs migrate cleanly to the Custom provider.
    @AppStorage("polishEndpoint") private var polishEndpoint: String = ""
    @AppStorage("contextAwarenessEnabled") private var contextAwarenessEnabled: Bool = false
    @AppStorage("tapDurationMs") private var tapDurationMs: Double = 200
    @AppStorage("followMouseScreen") private var followMouseScreen: Bool = false
    @AppStorage("panelPlacement") private var panelPlacementRaw: String = PanelPlacement.topRight.rawValue
    @AppStorage("unifiedPanelWidth") private var unifiedPanelWidth: Double = 320
    @AppStorage("unifiedPanelHeight") private var unifiedPanelHeight: Double = 280
    @AppStorage("unifiedSecretaryHeight") private var unifiedSecretaryHeight: Double = 300
    @AppStorage("secretaryPanelWidth") private var secretaryPanelWidth: Double = 320
    @AppStorage("secretaryPanelHeight") private var secretaryPanelHeight: Double = 480
    @AppStorage("workersPanelWidth") private var workersPanelWidth: Double = 300
    @AppStorage("workersPanelHeight") private var workersPanelHeight: Double = 420
    @AppStorage("taskOutputPanelWidth") private var taskOutputPanelWidth: Double = 420
    @AppStorage("taskOutputPanelHeight") private var taskOutputPanelHeight: Double = 620
    @AppStorage("panelDarkness") private var panelDarkness: Double = 0.55
    @AppStorage("panelBlur") private var panelBlur: Double = 0.6
    @AppStorage("developerModeEnabled") private var developerModeEnabled: Bool = false
    @AppStorage("verboseSTTLogs") private var verboseSTTLogs: Bool = false
    @AppStorage("secretaryBackend") private var secretaryBackend: String = "cli"
    @AppStorage("claudeAPIEndpoint") private var claudeAPIEndpoint: String = ""
    @AppStorage("claudeAPIToken") private var claudeAPIToken: String = ""
    @AppStorage("claudeAPIModel") private var claudeAPIModel: String = "claude-sonnet-4-6"
    @State private var templateManager = TemplateManager()
    @State private var selectedTemplateId: String = ""
    @State private var editingTemplateName: String = ""
    @State private var editingTemplatePrompt: String = ""
    @State private var templateSaved = false

    private let languages: [(code: String, name: String)] = [
        ("auto", "Auto-detect"),
        ("en", "English"),
        ("es", "Spanish"),
        ("fr", "French"),
        ("de", "German"),
        ("it", "Italian"),
        ("pt", "Portuguese"),
        ("ja", "Japanese"),
        ("ko", "Korean"),
        ("zh", "Chinese"),
        ("ar", "Arabic"),
        ("hi", "Hindi"),
        ("ru", "Russian"),
        ("nl", "Dutch"),
        ("sv", "Swedish"),
        ("pl", "Polish"),
        ("tr", "Turkish"),
    ]

    enum SettingsCategory: String, CaseIterable, Identifiable {
        case stt = "Dictation"
        case polish = "Polish"
        case agent = "Agent"
        case appearance = "Appearance"
        case shortcuts = "Shortcuts"
        case general = "Permission"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .stt: return "waveform"
            case .polish: return "sparkles"
            case .agent: return "person.badge.key"
            case .appearance: return "paintbrush"
            case .shortcuts: return "keyboard"
            case .general: return "gearshape"
            }
        }
    }

    @State private var selectedCategory: SettingsCategory = .stt

    var body: some View {
        HStack(spacing: 0) {
            // Category sidebar
            VStack(alignment: .leading, spacing: 2) {
                Text("Settings")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

                ForEach(SettingsCategory.allCases) { cat in
                    Button {
                        selectedCategory = cat
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: cat.icon)
                                .frame(width: 16)
                                .foregroundColor(selectedCategory == cat ? .accentColor : .secondary)
                            Text(cat.rawValue)
                                .font(.system(size: 12, weight: selectedCategory == cat ? .semibold : .regular))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(selectedCategory == cat ? Color.accentColor.opacity(0.12) : .clear)
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()
            }
            .frame(width: 130)
            .padding(.vertical, 4)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.5))

            Divider()

            // Detail panel
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch selectedCategory {
                    case .stt:
                        sttSettingsPanel()
                    case .polish:
                        polishSettingsPanel()
                    case .agent:
                        agentSettingsPanel()
                    case .appearance:
                        appearanceSettingsPanel()
                    case .shortcuts:
                        shortcutsSettingsPanel()
                    case .general:
                        generalSettingsPanel()
                    }

                    Spacer().frame(height: 30)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            migrateLegacyPolishConfig()
            PolishService.isEnabled = polishEnabled
            PolishService.provider = polishProvider
            PolishService.baseURL = polishBaseURL
            PolishService.model = polishModel
            PolishService.apiKey = currentPolishApiKey
            PolishService.contextAwarenessEnabled = contextAwarenessEnabled
            AppDelegate.vadSilenceThreshold = vadSilenceThreshold
            AppDelegate.vadThreshold = vadThreshold
            AppDelegate.minSpeechDuration = minSpeechDuration
            AppDelegate.followMouseScreen = followMouseScreen
            AppDelegate.panelPlacement = panelPlacement
            loadInitialTemplate()
            SpeakmoreConfig.bootstrapFromEnvironmentIfNeeded()
            if claudeApiKey.isEmpty, !SecretaryService.apiKey.isEmpty {
                claudeApiKey = SecretaryService.apiKey
            }
        }
    }

    private var panelPlacement: PanelPlacement {
        get { PanelPlacement(rawValue: panelPlacementRaw) ?? .topRight }
        set { panelPlacementRaw = newValue.rawValue }
    }

    // MARK: - Agent / Secretary Settings

    @ViewBuilder
    private func agentSettingsPanel() -> some View {
        // Secretary Backend selector
        settingsSection("Secretary Backend", icon: "cpu") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Execution Backend")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)

                Picker("", selection: $secretaryBackend) {
                    Text("Claude Code CLI").tag("cli")
                    Text("API Gateway").tag("api")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: secretaryBackend) { _, v in
                    AgentRuntimeFactory.backendKey = v
                }

                if secretaryBackend == "api" {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Gateway Endpoint")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                        TextField("https://your-gateway.example.com", text: $claudeAPIEndpoint)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .onChange(of: claudeAPIEndpoint) { _, v in
                                ClaudeAPIAgentRuntime.endpoint = v
                            }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Auth Token")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                        SecureField("Bearer token", text: $claudeAPIToken)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onChange(of: claudeAPIToken) { _, v in
                                ClaudeAPIAgentRuntime.token = v
                            }
                    }

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Model")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.secondary)
                            TextField("claude-sonnet-4-6", text: $claudeAPIModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 180)
                                .onChange(of: claudeAPIModel) { _, v in
                                    ClaudeAPIAgentRuntime.model = v
                                }
                        }
                    }

                    Text("Talks to an OpenAI-compatible gateway (OpenClaw, NemoClaw, or custom) with Bearer token auth.")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                } else {
                    Text("Uses the local Claude Code CLI. Ensure `claude` is installed.")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
        }

        Divider().padding(.horizontal, 24)

        settingsSection("Agent Runtime", icon: "brain") {
            VStack(alignment: .leading, spacing: 6) {
                let runtime = ClaudeCodeAgentRuntime()
                Text("Default backend: Claude Code CLI")
                    .font(.system(size: 12, weight: .semibold))

                Text(runtime.availabilityDescription)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)

                TextField("Claude executable path (optional)", text: $claudeCodeExecutablePath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Model")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                        TextField("claude-sonnet-4-5", text: $claudeModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 180)
                            .onChange(of: claudeModel) { _, v in SecretaryService.model = v }
                    }
                }
            }
        }

        Divider().padding(.horizontal, 24)

        // Planning API
        settingsSection("Planning API", icon: "brain.head.profile") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Provider")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)

                Picker("", selection: $planningProvider) {
                    Text("Anthropic").tag("anthropic")
                    Text("OpenAI Compatible").tag("openai-compatible")
                    Text("ChatJimmy").tag("chatjimmy")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: planningProvider) { _, v in
                    SecretaryService.planningProvider = v
                }

                if planningProvider == "openai-compatible" {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Endpoint URL")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                        TextField("https://api.deepinfra.com/v1", text: $planningEndpoint)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .onChange(of: planningEndpoint) { _, v in SecretaryService.planningEndpoint = v }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("API Key")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                        SecureField("sk-...", text: $planningApiKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onChange(of: planningApiKey) { _, v in SecretaryService.planningApiKey = v }
                    }

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Model")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(.secondary)
                            TextField("meta-llama/Meta-Llama-3.1-70B-Instruct", text: $planningModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                                .onChange(of: planningModel) { _, v in SecretaryService.planningModel = v }
                        }
                    }

                    Text("Works with DeepInfra, Together, Groq, Ollama, or any OpenAI-compatible /chat/completions endpoint.")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                } else if planningProvider == "chatjimmy" {
                    Text("Uses the Polish endpoint and model (configured in the Polish tab).")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    HStack(spacing: 4) {
                        Text("Base URL:")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                        Text(polishBaseURL)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.primary)
                    }

                    HStack(spacing: 4) {
                        Text("Model:")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                        Text(polishModel)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.primary)
                    }
                } else {
                    SecureField("sk-ant-...", text: $claudeApiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onChange(of: claudeApiKey) { _, v in SecretaryService.apiKey = v }

                    Text("Direct Anthropic API key for planning.")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    HStack(spacing: 8) {
                        Button {
                            SecretaryService.apiKey = claudeApiKey
                            saveClaudeKeyToEnv()
                            claudeKeySaved = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { claudeKeySaved = false }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: claudeKeySaved ? "checkmark.circle.fill" : "square.and.arrow.down")
                                Text(claudeKeySaved ? "Saved!" : "Save to .env")
                            }.font(.system(size: 12))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                Divider().padding(.vertical, 4)

                knobSlider(
                    label: "Planning Timeout",
                    value: $planningTimeout,
                    range: 10...300,
                    step: 10,
                    unit: "s",
                    help: "Max seconds to wait for the planning API response. (default: 120s)"
                )
                .onChange(of: planningTimeout) { _, v in SecretaryService.planningTimeout = v }
            }
        }

        Divider().padding(.horizontal, 24)

        // Wake words
        settingsSection("Wake Words", icon: "ear") {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Agent Tom, Hey Tom, Tom,", text: $agentWakeWordsRaw)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Text("Comma-separated. The LLM will use these to detect when you're addressing Tom.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            knobSlider(
                label: "Intent Confidence Threshold",
                value: $wakeIntentThreshold,
                range: 0.1...0.95,
                step: 0.05,
                unit: "",
                help: "Minimum confidence (0–1) to trigger Tom. Lower = more sensitive. (default: 0.6)"
            )
            .onChange(of: wakeIntentThreshold) { _, v in SecretaryService.intentThreshold = v }
        }

        Divider().padding(.horizontal, 24)

        // System prompt editor
        settingsSection("Agent System Prompt", icon: "text.quote") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Leave blank to use the default Tom prompt.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                TextEditor(text: $agentSystemPrompt)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(height: 150)
                    .border(Color.secondary.opacity(0.2))
                    .scrollContentBackground(.hidden)
                    .onChange(of: agentSystemPrompt) { _, v in
                        UserDefaults.standard.set(v, forKey: "agentSystemPrompt")
                    }
            }
        }

    }

    // MARK: - Appearance

    @ViewBuilder
    private func appearanceSettingsPanel() -> some View {
        settingsSection("Panel Transparency", icon: "circle.lefthalf.filled") {
            knobSlider(
                label: "Background Darkness",
                value: $panelDarkness,
                range: 0...1,
                step: 0.05,
                unit: "",
                help: "How dark the panel background is. 0 = fully transparent, 1 = solid black. (default: 0.55)"
            )

            knobSlider(
                label: "Blur Intensity",
                value: $panelBlur,
                range: 0...1,
                step: 0.05,
                unit: "",
                help: "Intensity of the frosted glass blur effect. 0 = no blur, 1 = full blur. (default: 0.6)"
            )
        }

        Divider().padding(.horizontal, 24)

        settingsSection("Panel Placement", icon: "display.2") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Panel position")
                    .font(.system(size: 12, weight: .medium))

                Picker("Panel position", selection: $panelPlacementRaw) {
                    ForEach(PanelPlacement.allCases) { placement in
                        Text(placement.title).tag(placement.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: panelPlacementRaw) { _, _ in
                    AppDelegate.panelPlacement = panelPlacement
                    AppDelegate.shared?.repositionPrimaryPanels()
                }

                Text("Controls where the floating dictation, secretary, and worker panels anchor on screen.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            Divider().padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 10) {
                Text("Default panel size")
                    .font(.system(size: 12, weight: .medium))

                panelSizeControls(
                    title: "Dictation",
                    width: $unifiedPanelWidth,
                    height: $unifiedPanelHeight,
                    widthRange: 0...1000,
                    heightRange: 0...1000
                )

                HStack(spacing: 12) {
                    Text("Secretary")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 70, alignment: .leading)

                    HStack(spacing: 4) {
                        Text("H")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                        TextField("", value: $unifiedSecretaryHeight, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 60)
                            .onChange(of: unifiedSecretaryHeight) { _, newValue in
                                unifiedSecretaryHeight = min(max(newValue, 0), 1000)
                                AppDelegate.shared?.applyPanelPreferences()
                            }
                    }

                    Text("same W")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary.opacity(0.5))
                }

                panelSizeControls(
                    title: "Tasks",
                    width: $secretaryPanelWidth,
                    height: $secretaryPanelHeight,
                    widthRange: 0...1000,
                    heightRange: 0...1000
                )


                panelSizeControls(
                    title: "Task Output",
                    width: $taskOutputPanelWidth,
                    height: $taskOutputPanelHeight,
                    widthRange: 0...1000,
                    heightRange: 0...1000
                )
            }

            Toggle(isOn: $followMouseScreen) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Follow mouse screen")
                        .font(.system(size: 12, weight: .medium))
                    Text("When showing the floating panels, place them on the screen that currently contains the mouse pointer.")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
            .onChange(of: followMouseScreen) { _, newValue in
                AppDelegate.followMouseScreen = newValue
                AppDelegate.shared?.repositionPrimaryPanels()
            }
        }
    }

    private func saveClaudeKeyToEnv() {
        SpeakmoreConfig.writeEnvValue(named: "ANTHROPIC_API_KEY", value: claudeApiKey)
    }

    // MARK: - Dictation (ElevenLabs STT)

    @ViewBuilder
    private func sttSettingsPanel() -> some View {
        // Provider picker
        settingsSection("Provider", icon: "server.rack") {
            Picker("", selection: $sttProviderRaw) {
                ForEach(STTProviderType.allCases) { provider in
                    Text(provider.rawValue).tag(provider.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(sttProvider.description)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }

        Divider().padding(.horizontal, 24)

        // Shared: API Key
        settingsSection("API Key", icon: "key.fill") {
            HStack(spacing: 6) {
                if showApiKey {
                    TextField("sk_...", text: $apiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onChange(of: apiKey) { _, newValue in
                            SpeakmoreConfig.dictationApiKey = newValue
                        }
                } else {
                    SecureField("sk_...", text: $apiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onChange(of: apiKey) { _, newValue in
                            SpeakmoreConfig.dictationApiKey = newValue
                        }
                }

                Button { showApiKey.toggle() } label: {
                    Image(systemName: showApiKey ? "eye.slash" : "eye")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(apiKey, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .foregroundColor(copied ? .green : .secondary)
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
            }

            if sttProvider == .elevenLabs {
                Text("Get your key at [elevenlabs.io/app/settings/api-keys](https://elevenlabs.io/app/settings/api-keys)")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            } else {
                Text("API key for your OpenAI-compatible service")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            Text("Changing the key updates the next recording session. Stop and start dictation to reconnect.")
                .font(.system(size: 10))
                .foregroundColor(.secondary)

            Button {
                SpeakmoreConfig.dictationApiKey = apiKey
                saveApiKeyToEnv()
                saved = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { saved = false }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: saved ? "checkmark.circle.fill" : "square.and.arrow.down")
                    Text(saved ? "Saved!" : "Save to .env")
                }
                .font(.system(size: 12))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }

        Divider().padding(.horizontal, 24)

        // Shared: Language
        settingsSection("Language", icon: "globe") {
            Picker("", selection: $language) {
                ForEach(languages, id: \.code) { lang in
                    Text(lang.name).tag(lang.code)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: 200)
            .onChange(of: language) { _, newValue in
                SpeakmoreConfig.selectedLanguage = newValue
            }

            Text("Auto-detect works well with clear audio")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }

        Divider().padding(.horizontal, 24)

        // Audio storage format
        settingsSection("Audio Storage", icon: "waveform") {
            Picker("", selection: Binding(
                get: { SpeakmoreConfig.audioStorageFormat.rawValue },
                set: { SpeakmoreConfig.audioStorageFormat = AudioStorageFormat(rawValue: $0) ?? .wav }
            )) {
                ForEach(AudioStorageFormat.allCases) { fmt in
                    Text(fmt.displayName).tag(fmt.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(SpeakmoreConfig.audioStorageFormat.description)
                .font(.system(size: 10))
                .foregroundColor(.secondary)

            Text("Applies to new recordings. Existing recordings are not affected. Re-transcription works with all formats.")
                .font(.system(size: 10))
                .foregroundColor(.secondary.opacity(0.7))
        }

        Divider().padding(.horizontal, 24)

        // Provider-specific settings
        switch sttProvider {
        case .elevenLabs:
            elevenLabsSettings()
        case .openAICompatible:
            openAICompatibleSettings()
        }
    }

    // MARK: - ElevenLabs-Specific Settings

    @ViewBuilder
    private func elevenLabsSettings() -> some View {
        settingsSection("Voice Activity Detection", icon: "waveform.badge.mic") {
            knobSlider(
                label: "Silence Threshold",
                value: $vadSilenceThreshold,
                range: 0.5...5.0,
                step: 0.1,
                unit: "s",
                help: "How long to wait after silence before committing. (default: 2.0s)"
            )

            knobSlider(
                label: "VAD Sensitivity",
                value: $vadThreshold,
                range: 0.1...0.9,
                step: 0.05,
                unit: "",
                help: "Speech detection threshold. Lower = more sensitive. (default: 0.40)"
            )

            knobSlider(
                label: "Min Speech Duration",
                value: $minSpeechDuration,
                range: 50...500,
                step: 10,
                unit: "ms",
                help: "Minimum speech length to trigger transcription. (default: 100ms)"
            )

            Button {
                applySTTSettings()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text("Apply (next session)")
                }
                .font(.system(size: 12))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .padding(.top, 4)

            Text("Changes apply on the next recording session")
                .font(.system(size: 10))
                .foregroundColor(.secondary.opacity(0.7))
        }
    }

    // MARK: - OpenAI-Compatible Settings

    @ViewBuilder
    private func openAICompatibleSettings() -> some View {
        settingsSection("Endpoint & Model", icon: "network") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Endpoint URL")
                    .font(.system(size: 11, weight: .medium))
                TextField("https://api.openai.com/v1/audio/transcriptions", text: $openaiEndpoint)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .onChange(of: openaiEndpoint) { _, newValue in
                        OpenAICompatibleSTTService.endpoint = newValue
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Model")
                    .font(.system(size: 11, weight: .medium))
                TextField("whisper-1", text: $openaiModel)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .onChange(of: openaiModel) { _, newValue in
                        OpenAICompatibleSTTService.model = newValue
                    }
            }

            Text("Auto-detects OpenAI /audio/transcriptions vs DeepInfra /inference upload shape")
                .font(.system(size: 10))
                .foregroundColor(.secondary)

            Text("Current support: final text only. No partial streaming, timestamps, or segment UI yet.")
                .font(.system(size: 10))
                .foregroundColor(.secondary.opacity(0.8))

            Text("Audio is recorded locally, then uploaded as WAV at the end")
                .font(.system(size: 10))
                .foregroundColor(.secondary.opacity(0.7))
        }
    }

    // MARK: - Polish

    @ViewBuilder
    private func polishSettingsPanel() -> some View {
        settingsSection("✨ Polish", icon: "sparkles") {
            Toggle(isOn: $polishEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Polish after dictation")
                        .font(.system(size: 12, weight: .medium))
                    Text("Send transcript to LM for cleanup before pasting")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
            .onChange(of: polishEnabled) { _, newValue in
                PolishService.isEnabled = newValue
            }

            Toggle(isOn: $contextAwarenessEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Context Awareness")
                        .font(.system(size: 12, weight: .medium))
                    Text("Capture on-screen text to improve transcription accuracy")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
            }
            .onChange(of: contextAwarenessEnabled) { _, newValue in
                PolishService.contextAwarenessEnabled = newValue
            }

            // Always visible, grayed out when disabled
            Group {
                providerPickerSection()

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Prompt Template")
                        .font(.system(size: 11, weight: .medium))

                    HStack {
                        Picker("", selection: $selectedTemplateId) {
                            ForEach(templateManager.templates) { tmpl in
                                Text(tmpl.name).tag(tmpl.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: 180)
                        .onChange(of: selectedTemplateId) { _, newValue in
                            templateManager.selectedId = newValue
                            if let tmpl = templateManager.selected {
                                editingTemplateName = tmpl.name
                                editingTemplatePrompt = tmpl.prompt
                            }
                        }

                        Button { addTemplate() } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button { deleteTemplate() } label: {
                            Image(systemName: "trash")
                                .foregroundColor(.red.opacity(0.7))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(templateManager.templates.count <= 1)
                    }

                    TextField("Template name", text: $editingTemplateName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))

                    TextEditor(text: $editingTemplatePrompt)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(height: 120)
                        .border(Color.secondary.opacity(0.2))
                        .scrollContentBackground(.hidden)

                    Text("Use {{user_message}} where the transcript should go")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    Button {
                        templateManager.updateTemplate(
                            selectedTemplateId,
                            name: editingTemplateName,
                            prompt: editingTemplatePrompt
                        )
                        templateSaved = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { templateSaved = false }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: templateSaved ? "checkmark.circle.fill" : "square.and.arrow.down")
                            Text(templateSaved ? "Saved!" : "Save Template")
                        }
                        .font(.system(size: 12))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .disabled(!polishEnabled)
            .opacity(polishEnabled ? 1.0 : 0.4)
        }
    }

    // MARK: - Polish · provider helpers

    private var polishProvider: PolishProvider {
        PolishProvider(rawValue: polishProviderRaw) ?? .openai
    }

    /// Returns the API key field bound to the currently-selected provider.
    private var currentPolishApiKey: String {
        switch polishProvider {
        case .openai:    return polishApiKeyOpenAI
        case .anthropic: return polishApiKeyAnthropic
        case .deepinfra: return polishApiKeyDeepInfra
        case .custom:    return polishApiKeyCustom
        }
    }

    private func setPolishApiKey(_ value: String) {
        switch polishProvider {
        case .openai:    polishApiKeyOpenAI = value
        case .anthropic: polishApiKeyAnthropic = value
        case .deepinfra: polishApiKeyDeepInfra = value
        case .custom:    polishApiKeyCustom = value
        }
        PolishService.apiKey = value
    }

    /// One-time migration: if the user had the old `polishEndpoint` pointing somewhere
    /// non-standard, drop them onto the Custom provider so we don't silently send their
    /// transcripts to a different host than they configured.
    private func migrateLegacyPolishConfig() {
        guard !polishEndpoint.isEmpty else { return }
        if polishProviderRaw == PolishProvider.openai.rawValue,
           polishBaseURL == PolishProvider.openai.defaultBaseURL {
            polishProviderRaw = PolishProvider.custom.rawValue
            polishBaseURL = polishEndpoint
        }
        polishEndpoint = ""
    }

    @ViewBuilder
    private func providerPickerSection() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Provider picker
            VStack(alignment: .leading, spacing: 4) {
                Text("Provider")
                    .font(.system(size: 11, weight: .medium))
                Picker("", selection: $polishProviderRaw) {
                    ForEach(PolishProvider.allCases) { p in
                        Text(p.displayName).tag(p.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: polishProviderRaw) { _, newRaw in
                    let new = PolishProvider(rawValue: newRaw) ?? .openai
                    polishBaseURL = new.defaultBaseURL
                    polishModel = PolishCatalog.defaultModel(for: new)
                    PolishService.provider = new
                    PolishService.baseURL = polishBaseURL
                    PolishService.model = polishModel
                    PolishService.apiKey = currentPolishApiKey
                }
            }

            // Model picker (or text field for Custom)
            VStack(alignment: .leading, spacing: 4) {
                Text("Model")
                    .font(.system(size: 11, weight: .medium))
                if polishProvider == .custom {
                    TextField("model-id", text: $polishModel)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .onChange(of: polishModel) { _, v in PolishService.model = v }
                } else {
                    Picker("", selection: $polishModel) {
                        ForEach(PolishCatalog.models(for: polishProvider)) { opt in
                            Text(opt.label).tag(opt.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .onChange(of: polishModel) { _, v in PolishService.model = v }
                    if let blurb = PolishCatalog.models(for: polishProvider)
                        .first(where: { $0.id == polishModel })?.blurb {
                        Text(blurb)
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                }
            }

            // Base URL — shown for all providers so power users can swap regions/proxies.
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Base URL")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    if polishBaseURL != polishProvider.defaultBaseURL && polishProvider != .custom {
                        Button("Reset") {
                            polishBaseURL = polishProvider.defaultBaseURL
                            PolishService.baseURL = polishBaseURL
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .font(.system(size: 10))
                    }
                }
                TextField(polishProvider.defaultBaseURL, text: $polishBaseURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .onChange(of: polishBaseURL) { _, v in PolishService.baseURL = v }
                Text("POSTs to " + polishBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            // API key — per-provider so switching presets doesn't lose other keys.
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("API Key")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    if !polishProvider.apiKeyURL.isEmpty {
                        Link("Get key ↗", destination: URL(string: polishProvider.apiKeyURL)!)
                            .font(.system(size: 10))
                    }
                }
                SecureField("sk-…", text: Binding(
                    get: { currentPolishApiKey },
                    set: { setPolishApiKey($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
            }
        }
    }

    // MARK: - Keyboard Shortcuts

    @ViewBuilder
    private func shortcutsSettingsPanel() -> some View {
        settingsSection("Keyboard Shortcuts", icon: "keyboard") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Built-in")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                shortcutLabel("Right ⌘", "Toggle dictation on/off")
                shortcutLabel("Right ⌥", "Toggle secretary/dictation mode")
                shortcutLabel("Right ⇧", "Commit current context (secretary) or send current turn (agent)")
                shortcutLabel("Right ⌘ + /", "Run all pending secretary tasks")
                shortcutLabel("Right ⌥ + .", "Toggle panel pin")
                shortcutLabel("Right ⌘ + M", "New session (clear history)")
                shortcutLabel("⌘ + ,", "Open settings")
                shortcutLabel("ESC", "Cancel dictation")

                Divider()

                Text("Tap Duration")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)

                knobSlider(
                    label: "Max Tap Hold",
                    value: $tapDurationMs,
                    range: 100...600,
                    step: 25,
                    unit: "ms",
                    help: "Max hold time to register as a tap vs. modifier hold. (default: 200ms)"
                )
                .onChange(of: tapDurationMs) { _, newValue in
                    AppDelegate.sharedTapDuration = newValue / 1000.0
                }

                Divider()

                Text("Custom (optional)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                shortcutRow("Toggle dictation", for: .toggleDictation)
                shortcutRow("Toggle polish", for: .togglePolish)
                shortcutRow("Cancel dictation", for: .cancelDictation)
            }
        }
    }

    // MARK: - General (Storage + Permissions)

    @ViewBuilder
    private func generalSettingsPanel() -> some View {
        settingsSection("Storage", icon: "folder") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Data Directory")
                    .font(.system(size: 11, weight: .medium))
                HStack(spacing: 6) {
                    Text(DataDirectory.root)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Button {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: DataDirectory.root)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.borderless)
                    .help("Reveal in Finder")
                }
                Text("Recordings, templates, and logs are stored here")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary.opacity(0.7))
            }
        }

        Divider().padding(.horizontal, 24)

        settingsSection("Developer", icon: "ladybug") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $developerModeEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable developer mode")
                            .font(.system(size: 12, weight: .medium))
                        Text("Turns on in-app log capture and shows the Logs tab. Leave this off in normal use to avoid extra disk-write overhead.")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                }

                Toggle(isOn: $verboseSTTLogs) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Verbose STT transport logs")
                            .font(.system(size: 12, weight: .medium))
                        Text("Show ElevenLabs chunk, partial, and committed transcript traces at runtime. Errors still appear even when this is off.")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }

        Divider().padding(.horizontal, 24)

        settingsSection("Permissions", icon: "lock.shield") {
            VStack(spacing: 12) {
                permissionCard(
                    icon: "mic.fill",
                    iconColor: .red,
                    name: "Microphone Access",
                    purpose: "Record your voice for transcription",
                    status: micPermission,
                    actionLabel: "Request Permission",
                    action: { requestMicPermission() },
                    settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
                )

                permissionCard(
                    icon: "accessibility",
                    iconColor: .blue,
                    name: "Accessibility Access",
                    purpose: "Paste transcribed text at your cursor position",
                    status: accessibilityPermission,
                    actionLabel: "Open System Settings",
                    action: {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    },
                    settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                )

                permissionCard(
                    icon: "rectangle.dashed.badge.record",
                    iconColor: .purple,
                    name: "Screen Recording Access",
                    purpose: "Understand context from your screen for transcript enhancement",
                    status: screenRecordingPermission,
                    actionLabel: "Request Permission",
                    action: { requestScreenRecordingPermission() },
                    settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                )
            }
        }
        .onAppear { checkAllPermissions() }
    }

    // MARK: - Components

    @ViewBuilder
    private func settingsSection<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundColor(.primary)

            content()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private func knobSlider(label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, unit: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text(unit == "ms" || unit == "px" ? "\(Int(value.wrappedValue))\(unit)" :
                     unit.isEmpty ? String(format: "%.2f", value.wrappedValue) :
                     String(format: "%.1f\(unit)", value.wrappedValue))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            Slider(value: value, in: range, step: step)
            Text(help)
                .font(.system(size: 10))
                .foregroundColor(.secondary.opacity(0.7))
        }
    }

    @ViewBuilder
    private func panelSizeControls(
        title: String,
        width: Binding<Double>,
        height: Binding<Double>,
        widthRange: ClosedRange<Double>,
        heightRange: ClosedRange<Double>
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
                .frame(width: 70, alignment: .leading)

            HStack(spacing: 4) {
                Text("W")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)
                TextField("", value: width, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 60)
                    .onChange(of: width.wrappedValue) { _, newValue in
                        width.wrappedValue = min(max(newValue, widthRange.lowerBound), widthRange.upperBound)
                        AppDelegate.shared?.applyPanelPreferences()
                    }
            }

            HStack(spacing: 4) {
                Text("H")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)
                TextField("", value: height, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(width: 60)
                    .onChange(of: height.wrappedValue) { _, newValue in
                        height.wrappedValue = min(max(newValue, heightRange.lowerBound), heightRange.upperBound)
                        AppDelegate.shared?.applyPanelPreferences()
                    }
            }

            Text("px")
                .font(.system(size: 10))
                .foregroundColor(.secondary.opacity(0.6))
        }
    }

    @ViewBuilder
    private func permissionCard(
        icon: String,
        iconColor: Color,
        name: String,
        purpose: String,
        status: PermissionStatus,
        actionLabel: String,
        action: @escaping () -> Void,
        settingsURL: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundColor(iconColor)
                    .frame(width: 28, height: 28)
                    .background(iconColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: 12, weight: .semibold))
                    Text(purpose)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }

                Spacer()

                // Refresh button
                Button {
                    checkAllPermissions()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .help("Refresh status")

                // Status indicator
                Group {
                    switch status {
                    case .granted:
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                    case .denied:
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.red)
                    case .unknown:
                        Image(systemName: "questionmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                }
                .font(.system(size: 14))
            }

            if status != .granted {
                Button {
                    action()
                    // Re-check after a short delay
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        checkAllPermissions()
                    }
                } label: {
                    HStack {
                        Text(actionLabel)
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(NSColor.controlBackgroundColor))
        )
    }

    // MARK: - Permission Helpers

    enum PermissionStatus {
        case granted, denied, unknown
    }

    private func checkAllPermissions() {
        // Microphone
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: micPermission = .granted
        case .denied, .restricted: micPermission = .denied
        default: micPermission = .unknown
        }

        // Accessibility
        accessibilityPermission = AXIsProcessTrusted() ? .granted : .denied

        // Screen Recording
        screenRecordingPermission = CGPreflightScreenCaptureAccess() ? .granted : .denied
    }

    private func requestMicPermission() {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                micPermission = granted ? .granted : .denied
            }
        }
    }

    private func requestScreenRecordingPermission() {
        CGRequestScreenCaptureAccess()
        // Also open System Settings since macOS typically requires manual toggle
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @ViewBuilder
    private func shortcutLabel(_ key: String, _ action: String) -> some View {
        HStack(spacing: 8) {
            Text(key)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.secondary.opacity(0.12))
                )
            Text(action)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder
    private func shortcutRow(_ label: String, for name: KeyboardShortcuts.Name) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
            Spacer()
            KeyboardShortcuts.Recorder(for: name)
        }
    }

    // MARK: - Actions

    private func applySTTSettings() {
        AppDelegate.vadSilenceThreshold = vadSilenceThreshold
        AppDelegate.vadThreshold = vadThreshold
        AppDelegate.minSpeechDuration = minSpeechDuration
    }

    private func saveApiKeyToEnv() {
        SpeakmoreConfig.writeEnvValue(named: "ELEVENLABS_API_KEY", value: apiKey)
    }

    private func addTemplate() {
        templateManager.addTemplate(name: "New Template", prompt: "{{user_message}}")
        if let tmpl = templateManager.selected {
            selectedTemplateId = tmpl.id
            editingTemplateName = tmpl.name
            editingTemplatePrompt = tmpl.prompt
        }
    }

    private func deleteTemplate() {
        templateManager.deleteTemplate(selectedTemplateId)
        if let tmpl = templateManager.selected {
            selectedTemplateId = tmpl.id
            editingTemplateName = tmpl.name
            editingTemplatePrompt = tmpl.prompt
        }
    }

    private func loadInitialTemplate() {
        templateManager.load()
        if let tmpl = templateManager.selected {
            selectedTemplateId = tmpl.id
            editingTemplateName = tmpl.name
            editingTemplatePrompt = tmpl.prompt
        }
    }
}
