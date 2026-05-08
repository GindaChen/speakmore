import SwiftUI
import AppKit

/// Siri-like floating overlay that shows waveform + partial transcript.
/// Appears top-right when fn is pressed, disappears when dictation stops.
struct DictationOverlayView: View {
    var engine: TranscriptionEngine
    @AppStorage("polishEnabled") private var polishEnabled: Bool = false
    @AppStorage("panelDarkness") private var panelDarkness: Double = 0.55
    @AppStorage("panelBlur") private var panelBlur: Double = 0.6

    var body: some View {
        VStack(spacing: 0) {
            // Header with inline audio indicator + controls
            headerArea
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)

            // Transcript (clips when panel is small — header always wins)
            transcriptArea
                .frame(minHeight: 0)
                .clipped()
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
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(
                    LinearGradient(
                        colors: engine.isAgentMode
                            ? [Color.green.opacity(0.5), Color.teal.opacity(0.4)]
                            : engine.isRecording
                                ? [Color.purple.opacity(0.4), Color.blue.opacity(0.3)]
                                : [Color.white.opacity(0.15), Color.white.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }

    // MARK: - Header

    private var headerArea: some View {
        HStack(spacing: 6) {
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
            if engine.isAgentMode {
                Text("🤖 Agent")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.12))
                    .clipShape(Capsule())
            }
            // Auto‑Paste badge
            if engine.autoPasteEnabled {
                Text("Auto‑Paste ON")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.blue.opacity(0.12))
                    .clipShape(Capsule())
            }

            // Pin toggle
            Button {
                engine.overlayPinned.toggle()
            } label: {
                Image(systemName: engine.overlayPinned ? "pin.fill" : "pin")
                    .font(.system(size: 10))
                    .foregroundStyle(engine.overlayPinned ? .orange : .secondary.opacity(0.5))
                    .rotationEffect(.degrees(engine.overlayPinned ? 0 : 45))
            }
            .buttonStyle(.borderless)
            .help(engine.overlayPinned ? "Unpin overlay" : "Pin overlay (keep visible)")

            Spacer()

            // Polish toggle
            Button {
                polishEnabled.toggle()
                PolishService.isEnabled = polishEnabled
            } label: {
                Image(systemName: polishEnabled ? "sparkles" : "sparkle")
                    .font(.system(size: 10))
                    .foregroundStyle(polishEnabled ? .purple : .secondary.opacity(0.5))
            }
            .buttonStyle(.borderless)
            .help(polishEnabled ? "Disable LLM polish" : "Enable LLM polish")

            // Cancel (visible when active)
            if !engine.isIdle {
                Button {
                    engine.cancelRecording()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.red.opacity(0.7))
                }
                .buttonStyle(.borderless)
                .help("Cancel dictation")
            }

            // Language picker dropdown
            Menu {
                Button("Auto-detect") { SpeakmoreConfig.selectedLanguage = "auto" }
                Divider()
                ForEach(Self.languages, id: \.code) { lang in
                    Button(lang.name) { SpeakmoreConfig.selectedLanguage = lang.code }
                }
            } label: {
                Text(SpeakmoreConfig.selectedLanguage.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary.opacity(0.7))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary)
                    .clipShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Settings gear
            Button {
                NSApp.activate(ignoringOtherApps: true)
                if let window = NSApp.windows.first(where: { $0 is NSWindow && !($0 is NSPanel) }) {
                    window.makeKeyAndOrderFront(nil)
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary.opacity(0.6))
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    // MARK: - Transcript

    private var transcriptArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if engine.isPolishing {
                        Text("✨ Polishing...")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.purple)
                        if !engine.polishedText.isEmpty {
                            Text(engine.polishedText)
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.primary)
                                .lineLimit(4)
                        }
                    } else if engine.store.committedSegments.isEmpty && engine.store.partialText.isEmpty {
                        Text(engine.isRecording ? "Listening..." : "Press right cmd to start")
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(.tertiary)
                            .italic()
                    } else {
                        ForEach(Array(engine.store.committedSegments.enumerated()), id: \.offset) { _, seg in
                            Text(seg)
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundStyle(.primary)
                        }
                        if !engine.store.partialText.isEmpty {
                            Text(engine.store.partialText)
                                .font(.system(size: 13, design: .rounded))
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

    // MARK: - Bottom Toolbar (removed — controls moved to header)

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
        case .recording: return "Dictating"
        case .connecting: return "Connecting..."
        case .stopping: return "Committing..."
        case .polishing: return "Polishing..."
        case .idle: return "Ready"
        }
    }
    // MARK: - Languages

    private struct LangOption {
        let code: String
        let name: String
    }

    private static let languages: [LangOption] = [
        .init(code: "en", name: "English"),
        .init(code: "zh", name: "中文"),
        .init(code: "ja", name: "日本語"),
        .init(code: "ko", name: "한국어"),
        .init(code: "es", name: "Español"),
        .init(code: "fr", name: "Français"),
        .init(code: "de", name: "Deutsch"),
        .init(code: "pt", name: "Português"),
        .init(code: "ru", name: "Русский"),
        .init(code: "ar", name: "العربية"),
    ]
}

// MARK: - MiniWaveIndicator (compact header indicator)

/// Compact 3-bar audio level indicator for inline use in headers.
/// Replaces the large waveform section to save vertical space.
struct MiniWaveIndicator: View {
    let level: CGFloat
    let isActive: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                let phase = CGFloat(i) * 0.35
                let variance = sin(phase + CGFloat(i) * 1.2) * 0.3 + 0.7
                let barHeight: CGFloat = isActive
                    ? 4 + level * 10.0 * variance
                    : 4

                RoundedRectangle(cornerRadius: 1)
                    .fill(
                        isActive
                            ? Color.purple.opacity(0.5 + Double(level) * 0.5)
                            : Color.gray.opacity(0.3)
                    )
                    .frame(width: 3, height: max(4, barHeight))
            }
        }
        .frame(height: 14)
        .animation(.easeOut(duration: 0.1), value: level)
    }
}

// MARK: - WaveBar (cross-platform)

/// Single bar in the waveform that reacts to real microphone audio levels.
struct WaveBar: View {
    let index: Int
    let barCount: Int
    let level: CGFloat

    var body: some View {
        let normalizedPos = CGFloat(index) / CGFloat(barCount)
        let baseHeight: CGFloat = 3
        let variance = sin(normalizedPos * .pi * 2.5 + CGFloat(index) * 0.3) * 0.3 + 0.7
        let height = baseHeight + level * 34.0 * variance

        RoundedRectangle(cornerRadius: 1.5)
            .fill(
                LinearGradient(
                    colors: barColors(normalizedPos: normalizedPos, level: level),
                    startPoint: .bottom,
                    endPoint: .top
                )
            )
            .frame(width: 4, height: max(baseHeight, height))
    }

    private func barColors(normalizedPos: CGFloat, level: CGFloat) -> [Color] {
        if level < 0.05 {
            return [Color.gray.opacity(0.3), Color.gray.opacity(0.2)]
        } else {
            let intensity = 0.5 + level * 0.5
            return [
                Color(hue: 0.75 + normalizedPos * 0.15, saturation: 0.7 * intensity, brightness: 0.8 * intensity),
                Color(hue: 0.85 + normalizedPos * 0.1, saturation: 0.6 * intensity, brightness: intensity)
            ]
        }
    }
}
