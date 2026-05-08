import Foundation

/// Sends transcript text to an LM endpoint (ChatJimmy by default) for polishing.
/// Uses the same `/api/chat` endpoint as the web app.
final class PolishService {

    /// ChatJimmy endpoint — direct, no proxy needed from native app (no CORS)
    static var endpoint: String = "https://chatjimmy.ai/api/chat"
    static var model: String = "llama3.1-8B"
    /// Whether polishing is enabled (set from Settings)
    static var isEnabled: Bool = false
    /// Whether to capture screen context for the LLM prompt
    static var contextAwarenessEnabled: Bool = false

    /// Polish the transcript using the selected template.
    /// Returns the polished text, streaming each chunk via the callback.
    /// Logs the full LLM query to `data/recordings/{id}.llm-log.txt`.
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

        // Build the prompt from template
        var userInput = transcript
        if let context = screenContext, !context.isEmpty {
            userInput = "[Screen Context]\n\(context)\n\n[Transcript]\n\(transcript)"
            print("[Polish] Including screen context (\(context.count) chars)")
        }
        let prompt = template.prompt.replacingOccurrences(of: "{{user_message}}", with: userInput)
        print("[Polish] Using template: \(template.name)")
        print("[Polish] Endpoint: \(endpoint)")
        print("[Polish] Model: \(model)")
        print("[Polish] Prompt:\n\(prompt)")

        // Build request
        guard let url = URL(string: endpoint) else {
            completion(.failure(PolishError.invalidEndpoint))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 60

        let body: [String: Any] = [
            "messages": [["role": "user", "content": prompt]],
            "chatOptions": ["selectedModel": model],
        ]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            completion(.failure(PolishError.serializationError))
            return
        }
        request.httpBody = bodyData

        let startTime = Date()

        // Streaming response
        let session = URLSession(configuration: .default)
        let task = session.dataTask(with: request) { data, response, error in
            let elapsed = Date().timeIntervalSince(startTime)

            if let error = error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }

            guard let httpResp = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(PolishError.noResponse)) }
                return
            }

            guard httpResp.statusCode == 200, let data = data else {
                let msg = data.flatMap { String(data: $0, encoding: .utf8) } ?? "HTTP \(httpResp.statusCode)"
                DispatchQueue.main.async { completion(.failure(PolishError.httpError(msg))) }
                return
            }

            var text = String(data: data, encoding: .utf8) ?? ""

            // Strip stats suffix if present (ChatJimmy sends <|stats|> at end)
            if let statsIdx = text.range(of: "<|stats|>") {
                text = String(text[..<statsIdx.lowerBound])
            }

            let polished = text.trimmingCharacters(in: .whitespacesAndNewlines)
            print("[Polish] Result (\(String(format: "%.1f", elapsed))s): \(polished.prefix(200))...")

            // Log full LLM query to file
            logQuery(template: template, prompt: prompt, result: polished, elapsed: elapsed, logPath: logPath)

            DispatchQueue.main.async {
                onChunk(polished)
                completion(.success(polished))
            }
        }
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
        Endpoint: \(endpoint)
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
        case httpError(String)

        var errorDescription: String? {
            switch self {
            case .emptyTranscript: return "No transcript to polish"
            case .invalidEndpoint: return "Invalid LM endpoint URL"
            case .serializationError: return "Failed to serialize request"
            case .noResponse: return "No response from LM"
            case .httpError(let msg): return "LM error: \(msg)"
            }
        }
    }
}
