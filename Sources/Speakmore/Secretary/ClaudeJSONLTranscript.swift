import Foundation

/// Parsed view model for Claude Code `stream-json` logs.
struct ClaudeJSONLTranscript {
    struct Entry: Identifiable, Equatable {
        enum Kind: Equatable {
            case prompt           // The task prompt that initiated execution
            case assistant        // Claude text response
            case thinking         // Claude's internal reasoning
            case toolUse          // Tool call with input
            case toolResult       // Tool call result
            case result(isError: Bool)  // Final result
            case system(subtype: String) // system/init, hook_started, hook_response
            case rateLimit        // rate_limit_event
        }

        let id: String
        let kind: Kind
        let title: String
        let body: String
        let detail: String?  // Extra metadata (e.g. model, duration, tools list)
        let isCollapsible: Bool  // Whether the body can be collapsed (long JSON, etc.)
    }

    let entries: [Entry]

    var finalResult: String? {
        entries.last(where: {
            if case .result = $0.kind { return true }
            return false
        })?.body
    }

    static func load(from url: URL) -> ClaudeJSONLTranscript {
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return parse(from: text)
    }

    static func parse(from text: String) -> ClaudeJSONLTranscript {
        var entries: [Entry] = []
        var seen = Set<String>()

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.first == "{",
                  let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = json["type"] as? String else {
                continue
            }

            switch type {
            case "assistant":
                parseAssistant(json, entries: &entries, seen: &seen)

            case "result":
                parseResult(json, entries: &entries, seen: &seen)

            case "system":
                parseSystem(json, entries: &entries, seen: &seen)

            case "rate_limit_event":
                parseRateLimit(json, entries: &entries, seen: &seen)

            default:
                // Dump raw JSON for unknown types so nothing is silently lost
                let rawJSON = prettyPrintedJSON(json)
                let body = rawJSON.isEmpty ? type : rawJSON
                appendEntry(
                    entries: &entries,
                    seen: &seen,
                    kind: .system(subtype: "unknown"),
                    title: "📦 \(type)",
                    body: body,
                    isCollapsible: true
                )
            }
        }

        return ClaudeJSONLTranscript(entries: entries)
    }

    // MARK: - Type Parsers

    private static func parseAssistant(_ json: [String: Any], entries: inout [Entry], seen: inout Set<String>) {
        guard let message = json["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]] else { return }

        let model = message["model"] as? String

        for item in content {
            let itemType = item["type"] as? String ?? "unknown"
            switch itemType {
            case "text":
                let text = (item["text"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                appendEntry(
                    entries: &entries,
                    seen: &seen,
                    kind: .assistant,
                    title: "Claude",
                    body: text,
                    detail: model
                )

            case "thinking":
                let thinking = (item["thinking"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !thinking.isEmpty else { continue }
                // Truncate very long thinking blocks for display
                let displayed = thinking.count > 500
                    ? String(thinking.prefix(500)) + "…"
                    : thinking
                appendEntry(
                    entries: &entries,
                    seen: &seen,
                    kind: .thinking,
                    title: "Thinking",
                    body: displayed
                )

            case "tool_use":
                let name = (item["name"] as? String ?? "Tool")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let toolId = item["id"] as? String
                let input = prettyPrintedJSON(item["input"])
                let body = input.isEmpty ? name : "\(name)\n\(input)"
                appendEntry(
                    entries: &entries,
                    seen: &seen,
                    kind: .toolUse,
                    title: "Tool: \(name)",
                    body: body,
                    detail: toolId
                )

            case "tool_result":
                let content = (item["content"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let isError = item["is_error"] as? Bool ?? false
                appendEntry(
                    entries: &entries,
                    seen: &seen,
                    kind: .toolResult,
                    title: isError ? "Tool Error" : "Tool Result",
                    body: content
                )

            default:
                continue
            }
        }
    }

    private static func parseResult(_ json: [String: Any], entries: inout [Entry], seen: inout Set<String>) {
        let isError = json["is_error"] as? Bool ?? false
        let result = (json["result"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let durationMs = json["duration_ms"] as? Int
        let numTurns = json["num_turns"] as? Int
        let stopReason = json["stop_reason"] as? String

        var detailParts: [String] = []
        if let d = durationMs { detailParts.append("\(String(format: "%.1f", Double(d)/1000))s") }
        if let n = numTurns { detailParts.append("\(n) turn\(n == 1 ? "" : "s")") }
        if let s = stopReason { detailParts.append(s) }

        appendEntry(
            entries: &entries,
            seen: &seen,
            kind: .result(isError: isError),
            title: isError ? "❌ Error" : "✅ Result",
            body: result,
            detail: detailParts.isEmpty ? nil : detailParts.joined(separator: " · ")
        )
    }

    private static func parseSystem(_ json: [String: Any], entries: inout [Entry], seen: inout Set<String>) {
        let subtype = json["subtype"] as? String ?? "unknown"

        switch subtype {
        case "init":
            let cwd = json["cwd"] as? String ?? ""
            let tools = json["tools"] as? [String] ?? []
            let toolsSummary = tools.isEmpty ? "" : tools.joined(separator: ", ")
            let body = cwd.isEmpty ? "Session initialized" : "cwd: \(cwd)"
            appendEntry(
                entries: &entries,
                seen: &seen,
                kind: .system(subtype: "init"),
                title: "⚙️ Init",
                body: body,
                detail: tools.isEmpty ? nil : "\(tools.count) tools: \(toolsSummary)"
            )

        case "hook_started":
            let hookName = json["hook_name"] as? String ?? "unknown"
            appendEntry(
                entries: &entries,
                seen: &seen,
                kind: .system(subtype: "hook"),
                title: "🪝 Hook",
                body: hookName
            )

        case "hook_response":
            // Hook responses are usually not interesting to show unless they have output
            let output = json["output"] as? String ?? ""
            if !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                appendEntry(
                    entries: &entries,
                    seen: &seen,
                    kind: .system(subtype: "hook"),
                    title: "🪝 Hook Response",
                    body: output.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }

        default:
            let sessionId = json["session_id"] as? String
            appendEntry(
                entries: &entries,
                seen: &seen,
                kind: .system(subtype: subtype),
                title: "System",
                body: subtype,
                detail: sessionId
            )
        }
    }

    private static func parseRateLimit(_ json: [String: Any], entries: inout [Entry], seen: inout Set<String>) {
        guard let info = json["rate_limit_info"] as? [String: Any] else { return }
        let status = info["status"] as? String ?? "unknown"
        let limitType = info["rateLimitType"] as? String ?? ""
        let isOverage = info["isUsingOverage"] as? Bool ?? false

        var body = "\(limitType): \(status)"
        if isOverage { body += " (overage)" }

        appendEntry(
            entries: &entries,
            seen: &seen,
            kind: .rateLimit,
            title: status == "allowed" ? "🟢 Rate Limit" : "🔴 Rate Limit",
            body: body
        )
    }

    // MARK: - Helpers

    private static func appendEntry(
        entries: inout [Entry],
        seen: inout Set<String>,
        kind: Entry.Kind,
        title: String,
        body: String,
        detail: String? = nil,
        isCollapsible: Bool = false
    ) {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let fingerprint = "\(title)|\(trimmed)"
        guard seen.insert(fingerprint).inserted else { return }

        entries.append(
            Entry(
                id: UUID().uuidString,
                kind: kind,
                title: title,
                body: trimmed,
                detail: detail,
                isCollapsible: isCollapsible
            )
        )
    }

    /// Parse and prepend the actual prompts from the agent log file.
    static func withPromptsFromLog(logURL: URL, transcript: ClaudeJSONLTranscript) -> ClaudeJSONLTranscript {
        guard let logText = try? String(contentsOf: logURL, encoding: .utf8) else { return transcript }

        var promptEntries: [Entry] = []

        // Parse system prompt
        let systemPrompt = parseLogSection(logText, marker: "[runtime] System prompt:")
        if !systemPrompt.isEmpty {
            promptEntries.append(Entry(
                id: "system-prompt-\(UUID().uuidString)",
                kind: .prompt,
                title: "🔧 System Prompt",
                body: systemPrompt,
                detail: nil,
                isCollapsible: true
            ))
        }

        // Parse user prompt
        let userPrompt = parseLogSection(logText, marker: "[runtime] User prompt:")
        if !userPrompt.isEmpty {
            promptEntries.append(Entry(
                id: "user-prompt-\(UUID().uuidString)",
                kind: .prompt,
                title: "📋 Prompt",
                body: userPrompt,
                detail: nil,
                isCollapsible: false
            ))
        }

        guard !promptEntries.isEmpty else { return transcript }
        return ClaudeJSONLTranscript(entries: promptEntries + transcript.entries)
    }

    /// Extract text between a `[runtime] ...:` marker and the next `[runtime]` marker.
    private static func parseLogSection(_ logText: String, marker: String) -> String {
        guard let markerRange = logText.range(of: marker) else { return "" }
        let afterMarker = logText[markerRange.upperBound...]
        // Find the next [runtime] marker or end of text
        let nextMarker = afterMarker.range(of: "[runtime] ")
        let endIndex = nextMarker?.lowerBound ?? afterMarker.endIndex
        return String(afterMarker[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func prettyPrintedJSON(_ value: Any?) -> String {
        guard let value else { return "" }
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted]),
              let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func summary(for type: String, json: [String: Any]) -> String {
        if let subtype = json["subtype"] as? String, !subtype.isEmpty {
            return subtype
        }
        if let sessionID = json["session_id"] as? String, !sessionID.isEmpty {
            return sessionID
        }
        return type
    }
}
