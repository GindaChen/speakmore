import Foundation

/// Sends transcript text to an OpenAI-compatible Chat Completions endpoint for polishing.
/// Works with OpenAI, Anthropic (`/v1` OpenAI-compat shim), DeepInfra, vLLM, Ollama,
/// LM Studio, and anything else that speaks `POST {base}/chat/completions`.
final class PolishService {

    /// Selected provider (drives default base URL + recommended model list).
    static var provider: PolishProvider = .openai
    /// Base URL — full request goes to `{baseURL}/chat/completions`.
    static var baseURL: String = PolishProvider.openai.defaultBaseURL
    /// Model ID sent in the request body.
    static var model: String = PolishCatalog.defaultModel(for: .openai)
    /// Bearer token for the provider.
    static var apiKey: String = ""
    /// Whether polishing is enabled (set from Settings)
    static var isEnabled: Bool = false
    /// Whether to capture screen context for the LLM prompt
    static var contextAwarenessEnabled: Bool = false

    /// Polish the transcript using the selected template.
    /// Streams chunks via `onChunk` and resolves with the final concatenated text.
    static func polish(
        transcript: String,
        template: PromptTemplate,
        screenContext: String? = nil,
        logPath: String? = nil,
        onChunk: @escaping (String) -> Void,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard !transcript.isEmpty else {
            completion(.failure(PolishError.emptyTranscript))
            return
        }

        guard !apiKey.isEmpty else {
            completion(.failure(PolishError.missingAPIKey(provider.displayName)))
            return
        }

        // Build prompt from template
        var userInput = transcript
        if let context = screenContext, !context.isEmpty {
            userInput = "[Screen Context]\n\(context)\n\n[Transcript]\n\(transcript)"
            print("[Polish] Including screen context (\(context.count) chars)")
        }
        let prompt = template.prompt.replacingOccurrences(of: "{{user_message}}", with: userInput)
        print("[Polish] Provider: \(provider.displayName) | Model: \(model)")
        print("[Polish] Template: \(template.name)")

        let urlString = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions"
        guard let url = URL(string: urlString) else {
            completion(.failure(PolishError.invalidEndpoint))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        // Anthropic's OpenAI-compat shim also accepts x-api-key; harmless on others.
        if provider == .anthropic {
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        request.timeoutInterval = 60

        let body: [String: Any] = [
            "model": model,
            "messages": [["role": "user", "content": prompt]],
            "stream": true,
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            completion(.failure(PolishError.serializationError))
            return
        }
        request.httpBody = bodyData

        let startTime = Date()
        let delegate = SSEDelegate(onChunk: onChunk) { result in
            let elapsed = Date().timeIntervalSince(startTime)
            switch result {
            case .success(let polished):
                print("[Polish] Result (\(String(format: "%.1f", elapsed))s): \(polished.prefix(200))...")
                logQuery(template: template, prompt: prompt, result: polished, elapsed: elapsed, logPath: logPath)
                DispatchQueue.main.async { completion(.success(polished)) }
            case .failure(let err):
                print("[Polish] Error: \(err.localizedDescription)")
                DispatchQueue.main.async { completion(.failure(err)) }
            }
        }
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        delegate.task = task
        task.resume()
    }

    /// Save LLM query details to log file for debugging
    private static func logQuery(template: PromptTemplate, prompt: String, result: String, elapsed: TimeInterval, logPath: String?) {
        let path: String
        if let explicit = logPath {
            path = explicit
        } else {
            let logDir = DataDirectory.recordings
            let timestamp = AudioCaptureManager.timestampString()
            path = "\(logDir)/\(timestamp).llm-log.txt"
        }
        let log = """
        === LLM Polish Log ===
        Time: \(Date())
        Elapsed: \(String(format: "%.1f", elapsed))s
        Provider: \(provider.displayName)
        Base URL: \(baseURL)
        Model: \(model)
        Template: \(template.name)

        === PROMPT ===
        \(prompt)

        === RESULT ===
        \(result)
        """
        try? log.write(toFile: path, atomically: true, encoding: .utf8)
        print("[Polish] Log saved: \(path)")
    }

    enum PolishError: LocalizedError {
        case emptyTranscript
        case invalidEndpoint
        case serializationError
        case noResponse
        case httpError(Int, String)
        case missingAPIKey(String)

        var errorDescription: String? {
            switch self {
            case .emptyTranscript: return "No transcript to polish"
            case .invalidEndpoint: return "Invalid LM endpoint URL"
            case .serializationError: return "Failed to serialize request"
            case .noResponse: return "No response from LM"
            case .httpError(let code, let msg): return "HTTP \(code): \(msg)"
            case .missingAPIKey(let p): return "\(p) API key is missing — add it in Polish settings"
            }
        }
    }
}

// MARK: - Streaming SSE delegate

/// Parses an OpenAI-style `text/event-stream` of `data: {json}\n\n` frames and
/// concatenates `choices[0].delta.content` into a final string.
private final class SSEDelegate: NSObject, URLSessionDataDelegate {
    fileprivate weak var task: URLSessionDataTask?
    private let onChunk: (String) -> Void
    private let onFinish: (Result<String, Error>) -> Void
    private var buffer = ""
    private var assembled = ""
    private var statusCode: Int = 0
    private var errorBody = Data()

    init(onChunk: @escaping (String) -> Void, onFinish: @escaping (Result<String, Error>) -> Void) {
        self.onChunk = onChunk
        self.onFinish = onFinish
    }

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse {
            statusCode = http.statusCode
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard statusCode == 200 else {
            errorBody.append(data)
            return
        }
        guard let chunk = String(data: data, encoding: .utf8) else { return }
        buffer += chunk
        // SSE frames are delimited by blank lines (\n\n).
        while let range = buffer.range(of: "\n\n") {
            let frame = String(buffer[..<range.lowerBound])
            buffer.removeSubrange(..<range.upperBound)
            handleFrame(frame)
        }
    }

    private func handleFrame(_ frame: String) {
        for line in frame.split(separator: "\n") {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { continue }
            guard let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let first = choices.first
            else { continue }
            let delta = first["delta"] as? [String: Any]
            // Streaming chunks: choices[0].delta.content
            if let content = delta?["content"] as? String, !content.isEmpty {
                assembled += content
                let snapshot = assembled
                DispatchQueue.main.async { self.onChunk(snapshot) }
            }
            // Some non-streaming providers may still send `message.content`.
            if let message = first["message"] as? [String: Any],
               let content = message["content"] as? String, !content.isEmpty {
                assembled += content
                let snapshot = assembled
                DispatchQueue.main.async { self.onChunk(snapshot) }
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            onFinish(.failure(error))
            return
        }
        guard statusCode == 200 else {
            let msg = String(data: errorBody, encoding: .utf8) ?? ""
            onFinish(.failure(PolishService.PolishError.httpError(statusCode, msg)))
            return
        }
        let final = assembled.trimmingCharacters(in: .whitespacesAndNewlines)
        if final.isEmpty {
            onFinish(.failure(PolishService.PolishError.noResponse))
        } else {
            onFinish(.success(final))
        }
    }
}
