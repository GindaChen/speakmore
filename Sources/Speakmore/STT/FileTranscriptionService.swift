import Foundation

/// Uploads an audio/video file to an OpenAI-compatible STT endpoint and returns the transcription.
/// Reuses the same endpoint/model/key configuration as `OpenAICompatibleSTTService`.
final class FileTranscriptionService {

    enum TranscriptionError: LocalizedError {
        case invalidURL
        case fileReadFailed
        case noData
        case apiError(String)
        case unexpectedResponse(String)

        var errorDescription: String? {
            switch self {
            case .invalidURL: return "Invalid endpoint URL"
            case .fileReadFailed: return "Failed to read audio file"
            case .noData: return "No data received from server"
            case .apiError(let msg): return msg
            case .unexpectedResponse(let msg): return "Unexpected response: \(msg)"
            }
        }
    }

    /// Supported audio/video file extensions.
    static let supportedExtensions: Set<String> = [
        "wav", "mp3", "m4a", "aiff", "mp4", "mov",
        "aac", "flac", "caf", "amr", "ogg", "opus", "3gp"
    ]

    /// MIME types for supported extensions.
    private static let mimeTypes: [String: String] = [
        "wav": "audio/wav",
        "mp3": "audio/mpeg",
        "m4a": "audio/mp4",
        "aiff": "audio/aiff",
        "mp4": "video/mp4",
        "mov": "video/quicktime",
        "aac": "audio/aac",
        "flac": "audio/flac",
        "caf": "audio/x-caf",
        "amr": "audio/amr",
        "ogg": "audio/ogg",
        "opus": "audio/opus",
        "3gp": "audio/3gpp",
    ]

    /// Transcribe the file at the given URL.
    /// - Parameters:
    ///   - fileURL: Local file URL of an audio/video file
    ///   - apiKey: API key for the STT service
    ///   - language: Optional language code
    ///   - onProgress: Called with status messages
    ///   - completion: Called with the transcription result
    func transcribe(
        fileURL: URL,
        apiKey: String,
        language: String?,
        onProgress: @escaping (String) -> Void,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let ext = fileURL.pathExtension.lowercased()
        let mimeType = Self.mimeTypes[ext] ?? "application/octet-stream"
        let filename = fileURL.lastPathComponent

        guard let fileData = try? Data(contentsOf: fileURL) else {
            completion(.failure(TranscriptionError.fileReadFailed))
            return
        }

        let endpoint = UserDefaults.standard.string(forKey: "openaiEndpoint")
            ?? "https://api.openai.com/v1/audio/transcriptions"
        let model = UserDefaults.standard.string(forKey: "openaiModel") ?? "whisper-1"

        let builtRequest: OpenAICompatibleTranscriptionRequest.BuiltRequest
        do {
            builtRequest = try OpenAICompatibleTranscriptionRequest.build(
                endpoint: endpoint,
                model: model,
                apiKey: apiKey,
                language: language,
                fileData: fileData,
                filename: filename,
                mimeType: mimeType
            )
        } catch {
            completion(.failure(TranscriptionError.invalidURL))
            return
        }

        var request = builtRequest.request
        request.timeoutInterval = 120  // Longer timeout for large files

        let sizeMB = String(format: "%.1f", Double(fileData.count) / 1_000_000)
        onProgress("Uploading \(filename) (\(sizeMB) MB)...")
        print("[FileTranscription] Uploading \(filename) (\(sizeMB) MB) to \(endpoint)")

        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                print("[FileTranscription] Error: \(error.localizedDescription)")
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }

            guard let data = data else {
                DispatchQueue.main.async { completion(.failure(TranscriptionError.noData)) }
                return
            }

            if let text = OpenAICompatibleTranscriptionRequest.parseTranscribedText(from: data) {
                print("[FileTranscription] Success: \"\(text.prefix(100))\"")
                DispatchQueue.main.async { completion(.success(text)) }
            } else if let raw = String(data: data, encoding: .utf8) {
                print("[FileTranscription] Unexpected: \(raw.prefix(300))")
                DispatchQueue.main.async {
                    if let msg = OpenAICompatibleTranscriptionRequest.extractErrorMessage(from: data) {
                        completion(.failure(TranscriptionError.apiError(msg)))
                    } else {
                        completion(.failure(TranscriptionError.unexpectedResponse(String(raw.prefix(200)))))
                    }
                }
            }
        }
        task.resume()
    }
}
