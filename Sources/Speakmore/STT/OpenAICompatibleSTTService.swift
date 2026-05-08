import Foundation

/// OpenAI-compatible STT service — records full audio and uploads at the end.
/// Works with: OpenAI Whisper API, DeepInfra, self-hosted whisper.cpp / faster-whisper.
///
/// The service collects audio chunks during recording and sends them as a single
/// multipart/form-data POST to `/v1/audio/transcriptions` when `sendCommit()` is called.
final class OpenAICompatibleSTTService: STTProvider {
    // MARK: - Callbacks
    var onSessionStarted: (() -> Void)?
    var onPartialTranscript: ((String) -> Void)?
    var onCommittedTranscript: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onDisconnected: (() -> Void)?

    // MARK: - Config (read from AppStorage via statics)
    static var endpoint: String = "https://api.openai.com/v1/audio/transcriptions"
    static var model: String = "whisper-1"

    private var apiKey: String = ""
    private var language: String?
    private var audioBuffer = Data()
    private var isActive = false

    // MARK: - STTProvider

    func connect(apiKey: String, language: String?) {
        self.apiKey = apiKey
        self.language = language
        audioBuffer = Data()
        isActive = true
        print("[OpenAI-STT] Session started (buffering audio)")
        DispatchQueue.main.async { self.onSessionStarted?() }
    }

    func disconnect() {
        isActive = false
        audioBuffer = Data()
        onDisconnected?()
    }

    func sendAudioChunk(_ base64Audio: String) {
        guard isActive else { return }
        if let decoded = Data(base64Encoded: base64Audio) {
            audioBuffer.append(decoded)
        }
    }

    func sendCommit() {
        guard isActive, !audioBuffer.isEmpty else {
            DispatchQueue.main.async { self.onCommittedTranscript?("") }
            return
        }

        let wavData = createWAV(from: audioBuffer)
        let endpoint = Self.endpoint
        let model = Self.model
        let apiKey = self.apiKey
        let language = self.language

        isActive = false

        print("[OpenAI-STT] Uploading \(wavData.count) bytes to \(endpoint)")
        DispatchQueue.main.async { self.onPartialTranscript?("Transcribing...") }

        // Background upload
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.uploadAudio(wavData: wavData, endpoint: endpoint, model: model, apiKey: apiKey, language: language)
        }
    }

    // MARK: - Upload

    private func uploadAudio(wavData: Data, endpoint: String, model: String, apiKey: String, language: String?) {
        let builtRequest: OpenAICompatibleTranscriptionRequest.BuiltRequest
        do {
            builtRequest = try OpenAICompatibleTranscriptionRequest.build(
                endpoint: endpoint,
                model: model,
                apiKey: apiKey,
                language: language,
                fileData: wavData,
                filename: "audio.wav",
                mimeType: "audio/wav"
            )
        } catch {
            DispatchQueue.main.async { self.onError?(error.localizedDescription) }
            return
        }

        var request = builtRequest.request
        request.timeoutInterval = 60

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }

            if let error = error {
                print("[OpenAI-STT] Error: \(error.localizedDescription)")
                DispatchQueue.main.async { self.onError?(error.localizedDescription) }
                return
            }

            guard let data = data else {
                DispatchQueue.main.async { self.onError?("No data received") }
                return
            }

            if let text = OpenAICompatibleTranscriptionRequest.parseTranscribedText(from: data) {
                print("[OpenAI-STT] Transcribed: \"\(text.prefix(100))\"")
                DispatchQueue.main.async { self.onCommittedTranscript?(text) }
            } else if let raw = String(data: data, encoding: .utf8) {
                print("[OpenAI-STT] Unexpected response: \(raw.prefix(300))")
                let message = OpenAICompatibleTranscriptionRequest.extractErrorMessage(from: data)
                    ?? "Unexpected: \(raw.prefix(200))"
                DispatchQueue.main.async { self.onError?(message) }
            }
        }
        task.resume()
    }

    // MARK: - WAV Encoding

    /// Wrap raw PCM 16kHz mono Int16 data in a WAV header.
    private func createWAV(from pcmData: Data) -> Data {
        let sampleRate: UInt32 = 16000
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcmData.count)
        let chunkSize = 36 + dataSize

        var wav = Data()
        wav.append("RIFF".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: chunkSize.littleEndian) { Data($0) })
        wav.append("WAVE".data(using: .ascii)!)
        wav.append("fmt ".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: UInt32(16).littleEndian) { Data($0) })  // subchunk1 size
        wav.append(withUnsafeBytes(of: UInt16(1).littleEndian) { Data($0) })   // PCM format
        wav.append(withUnsafeBytes(of: channels.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: sampleRate.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: byteRate.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: blockAlign.littleEndian) { Data($0) })
        wav.append(withUnsafeBytes(of: bitsPerSample.littleEndian) { Data($0) })
        wav.append("data".data(using: .ascii)!)
        wav.append(withUnsafeBytes(of: dataSize.littleEndian) { Data($0) })
        wav.append(pcmData)
        return wav
    }
}
