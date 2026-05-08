import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// "Transcribe Audio" tab — drag-and-drop or pick a file to transcribe via the STT API.
struct TranscribeFileView: View {
    @Binding var apiKey: String
    @Binding var language: String

    @State private var isDragOver = false
    @State private var isTranscribing = false
    @State private var statusMessage = ""
    @State private var transcribedText = ""
    @State private var errorMessage: String?
    @State private var selectedFileName: String?
    @State private var copied = false

    private let service = FileTranscriptionService()

    private let supportedFormats = "WAV, MP3, M4A, AIFF, MP4, MOV, AAC, FLAC, CAF, AMR, OGG, OPUS, 3GP"

    var body: some View {
        VStack(spacing: 0) {
            // Drop zone area
            VStack(spacing: 16) {
                Spacer()

                if isTranscribing {
                    // Progress state
                    VStack(spacing: 12) {
                        ProgressView()
                            .scaleEffect(1.2)

                        Text(statusMessage)
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundColor(.secondary)

                        if let name = selectedFileName {
                            Text(name)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.secondary.opacity(0.7))
                        }
                    }
                } else if !transcribedText.isEmpty {
                    // Result state
                    resultView
                } else {
                    // Idle / drop target state
                    dropTargetView
                }

                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)

            // Bottom bar with supported formats
            HStack {
                Text("Supported formats: \(supportedFormats)")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary.opacity(0.6))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.3))
        }
        .background(Color(NSColor.windowBackgroundColor))
        .onDrop(of: [.fileURL], isTargeted: $isDragOver) { providers in
            handleDrop(providers: providers)
        }
    }

    // MARK: - Drop Target

    private var dropTargetView: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.badge.arrow.up")
                .font(.system(size: 40))
                .foregroundColor(.secondary.opacity(isDragOver ? 0.8 : 0.4))

            Text("Drop audio or video file here")
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundColor(.secondary)

            Text("or")
                .font(.system(size: 12))
                .foregroundColor(.secondary.opacity(0.6))

            Button {
                chooseFile()
            } label: {
                Text("Choose File")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)

            if let error = errorMessage {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundColor(.orange)
                }
                .padding(.top, 4)
            }
        }
        .padding(40)
        .frame(maxWidth: 500)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    style: StrokeStyle(lineWidth: 2, dash: [8, 4])
                )
                .foregroundColor(isDragOver ? .accentColor : .secondary.opacity(0.3))
        )
        .animation(.easeOut(duration: 0.15), value: isDragOver)
    }

    // MARK: - Result View

    private var resultView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let name = selectedFileName {
                    Label(name, systemImage: "doc.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                }

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(transcribedText, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        Text(copied ? "Copied!" : "Copy")
                    }
                    .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    // Reset to idle
                    transcribedText = ""
                    selectedFileName = nil
                    errorMessage = nil
                    statusMessage = ""
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                        Text("New")
                    }
                    .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            ScrollView {
                Text(transcribedText)
                    .font(.system(size: 14, design: .rounded))
                    .foregroundColor(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(NSColor.controlBackgroundColor))
            )

            let wordCount = transcribedText.split(separator: " ").count
            Text("\(wordCount) word\(wordCount == 1 ? "" : "s")")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Actions

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        let types = FileTranscriptionService.supportedExtensions.compactMap { ext in
            UTType(filenameExtension: ext)
        }
        panel.allowedContentTypes = types
        panel.message = "Select an audio or video file to transcribe"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        transcribeFile(url: url)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }

        _ = provider.loadObject(ofClass: URL.self) { url, error in
            guard let url = url else { return }
            DispatchQueue.main.async {
                let ext = url.pathExtension.lowercased()
                if FileTranscriptionService.supportedExtensions.contains(ext) {
                    transcribeFile(url: url)
                } else {
                    errorMessage = "Unsupported format: .\(ext)"
                }
            }
        }
        return true
    }

    private func transcribeFile(url: URL) {
        guard !apiKey.isEmpty else {
            errorMessage = "No API key configured. Set it in Settings → Dictation."
            return
        }

        errorMessage = nil
        isTranscribing = true
        transcribedText = ""
        selectedFileName = url.lastPathComponent

        let lang = language == "auto" ? nil : language

        service.transcribe(
            fileURL: url,
            apiKey: apiKey,
            language: lang,
            onProgress: { message in
                DispatchQueue.main.async {
                    statusMessage = message
                }
            },
            completion: { result in
                DispatchQueue.main.async {
                    isTranscribing = false
                    switch result {
                    case .success(let text):
                        transcribedText = text
                    case .failure(let error):
                        errorMessage = error.localizedDescription
                    }
                }
            }
        )
    }
}
