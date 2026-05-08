import SwiftUI
import AVFoundation
import AppKit

/// First-launch onboarding wizard.
/// Steps: Welcome → API Key → Permissions → Claude Code → Done.
struct OnboardingView: View {
    var onComplete: () -> Void

    @State private var step = 0
    @State private var apiKey: String = SpeakmoreConfig.dictationApiKey
    @AppStorage("sttProvider") private var sttProviderRaw: String = STTProviderType.elevenLabs.rawValue
    @AppStorage("openaiEndpoint") private var openaiEndpoint: String = "https://api.openai.com/v1/audio/transcriptions"
    @AppStorage("openaiModel") private var openaiModel: String = "whisper-1"

    // Permission status
    @State private var micStatus: PermStatus = .unknown
    @State private var axStatus: PermStatus = .unknown

    // Claude Code
    @State private var claudeInstalled = false
    @State private var claudePath: String? = nil

    @State private var keySaved = false

    private let totalSteps = 4

    private var sttProvider: STTProviderType {
        STTProviderType(rawValue: sttProviderRaw) ?? .elevenLabs
    }

    var body: some View {
        VStack(spacing: 0) {
            // Progress dots
            HStack(spacing: 8) {
                ForEach(0..<totalSteps, id: \.self) { i in
                    Circle()
                        .fill(i == step ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 8, height: 8)
                }
            }
            .padding(.top, 24)

            Spacer()

            // Step content
            Group {
                switch step {
                case 0: welcomeStep
                case 1: apiKeyStep
                case 2: permissionsStep
                case 3: claudeCodeStep
                default: EmptyView()
                }
            }
            .frame(maxWidth: 420)
            .transition(.asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            ))

            Spacer()

            // Navigation
            HStack {
                if step > 0 {
                    Button("Back") {
                        withAnimation(.easeInOut(duration: 0.25)) { step -= 1 }
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                if step < totalSteps - 1 {
                    Button(step == 0 ? "Get Started" : "Next") {
                        withAnimation(.easeInOut(duration: 0.25)) { step += 1 }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                } else {
                    Button("Finish Setup") {
                        onComplete()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 30)
        }
        .frame(width: 520, height: 460)
        .background(Color(NSColor.windowBackgroundColor))
        .onAppear {
            checkPermissions()
            checkClaudeCode()
        }
    }

    // MARK: - Step 0: Welcome

    private var welcomeStep: some View {
        VStack(spacing: 16) {
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.linearGradient(
                    colors: [.blue, .purple],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))

            Text("Welcome to Speakmore")
                .font(.system(size: 28, weight: .bold, design: .rounded))

            Text("Voice dictation + AI assistant for macOS.\nPress **Right ⌘** to start dictating anywhere.")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .frame(maxWidth: 320)
        }
    }

    // MARK: - Step 1: API Key

    private var apiKeyStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Speech-to-Text Provider", systemImage: "server.rack")
                .font(.system(size: 16, weight: .semibold, design: .rounded))

            Picker("", selection: $sttProviderRaw) {
                ForEach(STTProviderType.allCases) { provider in
                    Text(provider.rawValue).tag(provider.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text(sttProvider.description)
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            Divider()

            Text("API Key")
                .font(.system(size: 13, weight: .medium))

            SecureField(sttProvider == .elevenLabs ? "sk_..." : "sk-...", text: $apiKey)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13, design: .monospaced))

            if sttProvider == .elevenLabs {
                Link("Get your key at elevenlabs.io →",
                     destination: URL(string: "https://elevenlabs.io/app/settings/api-keys")!)
                    .font(.system(size: 11))
            }

            if sttProvider == .openAICompatible {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Endpoint URL")
                        .font(.system(size: 11, weight: .medium))
                    TextField("https://api.openai.com/v1/audio/transcriptions", text: $openaiEndpoint)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                }
            }

            HStack(spacing: 10) {
                Button {
                    SpeakmoreConfig.dictationApiKey = apiKey
                    SpeakmoreConfig.writeEnvValue(named: sttProvider == .elevenLabs ? "ELEVENLABS_API_KEY" : "OPENAI_API_KEY", value: apiKey)
                    keySaved = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { keySaved = false }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: keySaved ? "checkmark.circle.fill" : "square.and.arrow.down")
                        Text(keySaved ? "Saved!" : "Save to .env")
                    }
                    .font(.system(size: 12))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Text("You can change this later in Settings.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 40)
    }

    // MARK: - Step 2: Permissions

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Permissions", systemImage: "lock.shield")
                .font(.system(size: 16, weight: .semibold, design: .rounded))

            Text("Speakmore needs these permissions to work correctly.")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            permCard(
                icon: "mic.fill",
                color: .red,
                name: "Microphone",
                purpose: "Record your voice for transcription",
                status: micStatus,
                action: {
                    AVCaptureDevice.requestAccess(for: .audio) { granted in
                        DispatchQueue.main.async {
                            micStatus = granted ? .granted : .denied
                        }
                    }
                },
                actionLabel: "Request Permission"
            )

            permCard(
                icon: "accessibility",
                color: .blue,
                name: "Accessibility",
                purpose: "Intercept keyboard shortcuts & paste text at cursor",
                status: axStatus,
                action: {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                },
                actionLabel: "Open System Settings"
            )

            Button {
                checkPermissions()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                    Text("Refresh Status")
                }
                .font(.system(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 40)
    }

    // MARK: - Step 3: Claude Code

    private var claudeCodeStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("AI Agent (Optional)", systemImage: "brain")
                .font(.system(size: 16, weight: .semibold, design: .rounded))

            Text("Speakmore can use Claude Code CLI as an AI agent backend for voice-controlled coding tasks.")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            HStack(spacing: 12) {
                Image(systemName: claudeInstalled ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundColor(claudeInstalled ? .green : .orange)
                    .font(.system(size: 24))

                VStack(alignment: .leading, spacing: 2) {
                    Text(claudeInstalled ? "Claude Code CLI found" : "Claude Code CLI not found")
                        .font(.system(size: 13, weight: .semibold))

                    if let path = claudePath {
                        Text(path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                    } else {
                        Text("Install it to enable voice-controlled coding.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(NSColor.controlBackgroundColor))
            )

            if !claudeInstalled {
                Link("Install Claude Code CLI →",
                     destination: URL(string: "https://docs.anthropic.com/en/docs/claude-code/getting-started")!)
                    .font(.system(size: 12))
            }

            HStack(spacing: 8) {
                Button {
                    checkClaudeCode()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("Re-check")
                    }
                    .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Text("This is optional — dictation works without it.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("You're all set! 🎉")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))

                Text("Press **Right ⌘** to start dictating. Open Settings anytime to adjust configuration.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 40)
    }

    // MARK: - Helpers

    enum PermStatus {
        case granted, denied, unknown
    }

    private func checkPermissions() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: micStatus = .granted
        case .denied, .restricted: micStatus = .denied
        default: micStatus = .unknown
        }
        axStatus = AXIsProcessTrusted() ? .granted : .denied
    }

    private func checkClaudeCode() {
        let runtime = ClaudeCodeAgentRuntime()
        claudeInstalled = runtime.isAvailable
        if claudeInstalled {
            // Extract path from availability description
            let desc = runtime.availabilityDescription
            if let range = desc.range(of: "at ") {
                claudePath = String(desc[range.upperBound...])
            }
        } else {
            claudePath = nil
        }
    }

    @ViewBuilder
    private func permCard(
        icon: String,
        color: Color,
        name: String,
        purpose: String,
        status: PermStatus,
        action: @escaping () -> Void,
        actionLabel: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundColor(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 12, weight: .semibold))
                Text(purpose)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            Spacer()

            if status == .granted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.system(size: 14))
            } else {
                Button(actionLabel) {
                    action()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { checkPermissions() }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(NSColor.controlBackgroundColor))
        )
    }
}
