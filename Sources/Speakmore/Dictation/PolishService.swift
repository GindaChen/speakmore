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

        // Wrap input in XML tags. Small models honor structural delimiters far more
        // reliably than "do not add commentary" instructions, and the response parser
        // can extract the polished body even if the model adds preamble.
        var wrappedInput = "<transcript>\n\(transcript)\n</transcript>"
        if let context = screenContext, !context.isEmpty {
            wrappedInput = "<screen_context>\n\(context)\n</screen_context>\n\n" + wrappedInput
            print("[Polish] Including screen context (\(context.count) chars)")
        }
        let userMessage = template.prompt.replacingOccurrences(of: "{{user_message}}", with: wrappedInput)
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

        // Build messages with a strict format-contract system prompt and (for Anthropic)
        // a prefilled assistant turn that locks the model into the <polished> tag.
        var messages: [[String: Any]] = [
            ["role": "system", "content": Self.systemPrompt],
            ["role": "user",   "content": userMessage],
        ]
        if provider == .anthropic {
            // Prefill: the assistant's first generated tokens come AFTER this string,
            // which forces it to continue inside <polished>…</polished>.
            messages.append(["role": "assistant", "content": "<polished>"])
        }

        var body: [String: Any] = [
            "model": model,
            "messages": messages,
            "stream": true,
            "temperature": 0.2,
        ]
        // Hint the model to stop after the closing tag — most providers honor this.
        body["stop"] = ["</polished>"]

        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            completion(.failure(PolishError.serializationError))
            return
        }
        request.httpBody = bodyData

        let startTime = Date()
        let prefilled = (provider == .anthropic) ? "<polished>" : ""
        let delegate = SSEDelegate(prefilled: prefilled, onChunk: { partial in
            // Emit the *extracted* in-progress text to the UI, not the raw stream
            // (otherwise the user briefly sees "<polished>" leak through).
            let visible = Self.extractPolished(from: partial, partial: true)
            onChunk(visible)
        }) { result in
            let elapsed = Date().timeIntervalSince(startTime)
            switch result {
            case .success(let raw):
                let polished = Self.extractPolished(from: raw, partial: false)
                print("[Polish] Result (\(String(format: "%.1f", elapsed))s): \(polished.prefix(200))...")
                logQuery(template: template, prompt: userMessage, result: polished, elapsed: elapsed, logPath: logPath)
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

    // MARK: - Prompt engineering

    /// Format-contract system prompt. Small models follow XML delimiters far more
    /// reliably than English "only output X" rules — pairing both makes the polish
    /// output deterministic enough to paste straight into the user's terminal.
    static let systemPrompt: String = """
    You are a transcript-polishing assistant.

    Input contract:
    - The user message contains a raw audio transcript wrapped in <transcript>…</transcript>.
    - It may also contain <screen_context>…</screen_context> with text from the user's screen for disambiguation only — do NOT polish, quote, or include that context in your output.

    Output contract — these rules are absolute:
    1. Reply with EXACTLY one block: <polished>…</polished>.
    2. No text before <polished>. No text after </polished>. No markdown fences. No quotes around the result. No preamble like "Here is" or "Sure".
    3. Inside <polished>: fix grammar, spelling, punctuation, and capitalization. Remove disfluencies (um, uh, er, like, you know, I mean) only when they are filler.
    4. Preserve the speaker's language, meaning, tone, named entities, code, URLs, numbers, and quoted text exactly. Do not translate, summarize, paraphrase, censor, or add information.
    5. If the input is already clean, repeat it verbatim inside the tags.
    6. If the input transcript is empty or only whitespace, output empty tags: <polished></polished>.
    """

    /// Pulls the polished body out of `<polished>…</polished>`. Falls back to the raw
    /// (lightly cleaned) text when the model ignored the contract — better to paste
    /// something usable than an empty string. When `partial: true`, accepts unclosed
    /// tags so the streaming UI can show progress.
    static func extractPolished(from raw: String, partial: Bool) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if let openRange = trimmed.range(of: "<polished>") {
            let bodyStart = openRange.upperBound
            if let closeRange = trimmed.range(of: "</polished>", range: bodyStart..<trimmed.endIndex) {
                return String(trimmed[bodyStart..<closeRange.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if partial {
                return String(trimmed[bodyStart...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // No tags — model ignored the contract. Strip common preambles + surrounding quotes.
        var cleaned = trimmed
        for prefix in ["Here is the polished text:", "Here's the polished text:",
                       "Here is the corrected text:", "Here's the corrected text:",
                       "Polished:", "Corrected:", "Output:"] {
            if cleaned.lowercased().hasPrefix(prefix.lowercased()) {
                cleaned = String(cleaned.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        if (cleaned.hasPrefix("\"") && cleaned.hasSuffix("\"")) ||
           (cleaned.hasPrefix("\u{201C}") && cleaned.hasSuffix("\u{201D}")) {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        return cleaned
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

    init(prefilled: String = "",
         onChunk: @escaping (String) -> Void,
         onFinish: @escaping (Result<String, Error>) -> Void) {
        self.onChunk = onChunk
        self.onFinish = onFinish
        // For Anthropic prefill, the assistant's stream picks up *after* "<polished>".
        // Seed the buffer so extractPolished sees the full envelope.
        self.assembled = prefilled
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
