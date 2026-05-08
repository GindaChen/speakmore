import Foundation

/// WebSocket client for ElevenLabs Realtime Speech-to-Text API.
///
/// Protocol reference:
/// - Connect: `wss://api.elevenlabs.io/v1/speech-to-text/realtime`
/// - Send: `{"type":"input_audio_chunk","audio_base_64":"...","sample_rate":16000}`
/// - Receive: `session_started`, `partial_transcript`, `committed_transcript`
final class ElevenLabsSTTService: STTProvider {
    private var webSocketTask: URLSessionWebSocketTask?
    private let session = URLSession(configuration: .default)
    private var isConnected = false

    // MARK: - Callbacks
    var onSessionStarted: (() -> Void)?
    var onPartialTranscript: ((String) -> Void)?
    var onCommittedTranscript: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onDisconnected: (() -> Void)?

    // MARK: - Connection

    func connect(apiKey: String, language: String? = nil) {
        var components = URLComponents(string: "wss://api.elevenlabs.io/v1/speech-to-text/realtime")!
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "encoding", value: "pcm_16000"),
            URLQueryItem(name: "commit_strategy", value: "vad"),
            URLQueryItem(name: "vad_silence_threshold_secs", value: String(format: "%.1f", AppDelegate.vadSilenceThreshold)),
            URLQueryItem(name: "vad_threshold", value: String(format: "%.2f", AppDelegate.vadThreshold)),
            URLQueryItem(name: "min_speech_duration_ms", value: "\(Int(AppDelegate.minSpeechDuration))"),
        ]
        if let language = language {
            queryItems.append(URLQueryItem(name: "language_code", value: language))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            onError?("Failed to construct WebSocket URL")
            return
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        // Auth via header, not query param
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")

        webSocketTask = session.webSocketTask(with: request)
        webSocketTask?.resume()
        isConnected = true

        receiveMessages()
    }

    func disconnect() {
        isConnected = false
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        onDisconnected?()
    }

    // MARK: - Sending

    /// Ask the server to commit any remaining partial audio
    func sendCommit() {
        guard isConnected else { return }
        // Send an empty audio chunk with commit flag to flush the buffer
        let message = "{\"message_type\":\"input_audio_chunk\",\"audio_base_64\":\"\",\"sample_rate\":16000,\"commit\":true}"
        webSocketTask?.send(.string(message)) { error in
            if let error = error {
                print("[ElevenLabsSTT] Commit send error: \(error.localizedDescription)")
            } else {
                sttVerboseLog("[ElevenLabsSTT] Sent commit flush")
            }
        }
    }

    // MARK: - Sending Audio

    private var chunkCount = 0

    func sendAudioChunk(_ base64Audio: String) {
        guard isConnected else { return }

        let message: [String: Any] = [
            "message_type": "input_audio_chunk",
            "audio_base_64": base64Audio,
            "sample_rate": 16000
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let jsonString = String(data: data, encoding: .utf8) else {
            return
        }

        chunkCount += 1
        if chunkCount <= 5 || chunkCount % 20 == 0 {
            sttVerboseLog("[ElevenLabsSTT] Sending chunk #\(chunkCount), size: \(base64Audio.count) chars")
        }

        webSocketTask?.send(.string(jsonString)) { [weak self] error in
            if let error = error {
                print("[ElevenLabsSTT] Send error: \(error.localizedDescription)")
                self?.onError?(error.localizedDescription)
            }
        }
    }

    // MARK: - Receiving Messages

    private func receiveMessages() {
        guard isConnected else { return }

        webSocketTask?.receive { [weak self] result in
            guard let self = self else { return }

            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handleMessage(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.handleMessage(text)
                    }
                @unknown default:
                    break
                }
                // Continue listening
                self.receiveMessages()

            case .failure(let error):
                if self.isConnected {
                    print("[ElevenLabsSTT] Receive error: \(error.localizedDescription)")
                    self.onError?(error.localizedDescription)
                    self.isConnected = false
                    self.onDisconnected?()
                }
            }
        }
    }

    private func handleMessage(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            sttVerboseLog("[ElevenLabsSTT] Failed to parse: \(text.prefix(200))")
            return
        }

        // ElevenLabs uses both "type" and "message_type" in different responses
        guard let type = (json["type"] as? String) ?? (json["message_type"] as? String) else {
            sttVerboseLog("[ElevenLabsSTT] Unknown message: \(text.prefix(200))")
            return
        }

        sttVerboseLog("[ElevenLabsSTT] << \(type): \(text.prefix(300))")

        switch type {
        case "session_started":
            sttVerboseLog("[ElevenLabsSTT] Session started")
            DispatchQueue.main.async { self.onSessionStarted?() }

        case "partial_transcript":
            let transcript = json["text"] as? String ?? ""
            sttVerboseLog("[ElevenLabsSTT] Partial: \"\(transcript)\"")
            DispatchQueue.main.async { self.onPartialTranscript?(transcript) }

        case "committed_transcript":
            let transcript = json["text"] as? String ?? ""
            sttVerboseLog("[ElevenLabsSTT] Committed: \"\(transcript)\"")
            DispatchQueue.main.async { self.onCommittedTranscript?(transcript) }

        case "committed_transcript_with_timestamps":
            let transcript = json["text"] as? String ?? ""
            sttVerboseLog("[ElevenLabsSTT] CommittedTS: \"\(transcript)\"")
            DispatchQueue.main.async { self.onCommittedTranscript?(transcript) }

        default:
            // Log full details for any unrecognized event
            let errorMsg = (json["error"] as? String) ?? (json["message"] as? String) ?? "no detail"
            print("[ElevenLabsSTT] Event '\(type)': \(errorMsg)")
            if type.contains("error") || type == "auth_error" || type == "quota_exceeded" {
                DispatchQueue.main.async { self.onError?("\(type): \(errorMsg)") }
            }
        }
    }
}
