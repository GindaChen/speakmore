import Foundation

enum SecretaryIntentClassifier {
    struct RawIntentJSON: Codable {
        let addressed: Bool
        let readyToAct: Bool
        let confidence: Double
        let reason: String

        enum CodingKeys: String, CodingKey {
            case addressed
            case readyToAct = "ready_to_act"
            case confidence
            case reason
        }
    }

    static func parseDecision(from responseText: String) -> SecretaryIntentDecision? {
        var cleaned = responseText
        if let statsIdx = cleaned.range(of: "<|stats|>") {
            cleaned = String(cleaned[..<statsIdx.lowerBound])
        }

        var jsonStr = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = jsonStr.range(of: "{"),
           let end = jsonStr.range(of: "}", options: .backwards) {
            jsonStr = String(jsonStr[start.lowerBound..<end.upperBound])
        }

        guard let data = jsonStr.data(using: .utf8),
              let intent = try? JSONDecoder().decode(RawIntentJSON.self, from: data) else {
            return nil
        }

        return SecretaryIntentDecision(
            addressed: intent.addressed,
            readyToAct: intent.readyToAct,
            confidence: intent.confidence,
            reason: intent.reason
        )
    }

    static func ruleBasedDecision(
        triggerText: String,
        context: String,
        wakeWords: [String],
        continuationActive: Bool = false
    ) -> SecretaryIntentDecision? {
        let lower = triggerText.lowercased()
        let combined = (context + " " + triggerText).lowercased()
        let hasExplicitAgentAddress = containsExplicitAgentAddress(in: lower, wakeWords: wakeWords)
        let isAddressed = hasExplicitAgentAddress || continuationActive
        let hasDirectRequest = containsDirectRequestMarker(in: lower)
        let hasWaitMarker = containsWaitMarker(in: combined)
        let hasVagueMarker = containsVagueMarker(in: combined)
        let hasIncompleteWakeWord = containsIncompleteWakeWord(in: lower, wakeWords: wakeWords)
        let hasIncompleteDirectRequest = containsIncompleteDirectRequest(in: lower)

        if looksLikeThirdPersonTomReference(lower) {
            return SecretaryIntentDecision(
                addressed: false,
                readyToAct: false,
                confidence: 0.99,
                reason: "third-person mention"
            )
        }

        if hasWaitMarker && isAddressed {
            return SecretaryIntentDecision(
                addressed: true,
                readyToAct: false,
                confidence: 0.99,
                reason: "asked to wait"
            )
        }

        if hasIncompleteWakeWord || hasIncompleteDirectRequest {
            return SecretaryIntentDecision(
                addressed: isAddressed,
                readyToAct: false,
                confidence: 0.98,
                reason: "addressed but incomplete"
            )
        }

        if isAddressed && hasDirectRequest && !hasVagueMarker {
            return SecretaryIntentDecision(
                addressed: true,
                readyToAct: true,
                confidence: 0.97,
                reason: "clear direct request"
            )
        }

        if continuationActive {
            return SecretaryIntentDecision(
                addressed: true,
                readyToAct: false,
                confidence: 0.82,
                reason: "continuing request"
            )
        }

        if !hasExplicitAgentAddress {
            return SecretaryIntentDecision(
                addressed: false,
                readyToAct: false,
                confidence: 0.95,
                reason: "ambient conversation"
            )
        }

        return nil
    }

    static func normalize(
        _ decision: SecretaryIntentDecision,
        triggerText: String,
        wakeWords: [String],
        continuationActive: Bool = false
    ) -> SecretaryIntentDecision {
        let lower = triggerText.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        if looksLikeThirdPersonTomReference(lower) {
            return SecretaryIntentDecision(
                addressed: false,
                readyToAct: false,
                confidence: max(decision.confidence, 0.99),
                reason: "third-person mention"
            )
        }

        if containsIncompleteWakeWord(in: lower, wakeWords: wakeWords)
            || containsIncompleteDirectRequest(in: lower)
        {
            return SecretaryIntentDecision(
                addressed: true,
                readyToAct: false,
                confidence: max(decision.confidence, 0.98),
                reason: "addressed but incomplete"
            )
        }

        if continuationActive && !decision.addressed {
            return SecretaryIntentDecision(
                addressed: true,
                readyToAct: false,
                confidence: max(decision.confidence, 0.82),
                reason: "continuing request"
            )
        }

        return decision
    }

    static func buildPrompt(triggerText: String, context: String, wakeWords: String, screenContext: String? = nil) -> String {
        var prompt = """
        Reply ONLY with JSON. No markdown. No extra text.
        Use exactly this schema:
        {"addressed":true,"ready_to_act":false,"confidence":0.85,"reason":"short reason"}

        Decide whether the user is talking to the secretary agent and whether there is enough detail to start work now.
        The app is always listening, but most spoken text is ambient conversation. Do not mark addressed=true unless the user is clearly talking to the agent.

        Example wake words: \(wakeWords)
        Latest phrase: '\(triggerText)'
        Recent context: '\(context)'

        Rules:
        - addressed=true only if the user explicitly addresses the agent by name or role, such as "Agent Tom", "Tom", or "Secretary".
        - addressed=false for ambient conversation, narration, or third-person references to Tom like "Tom said the numbers were off".
        - addressed=false if the phrase is just normal commentary, even if it contains "you should", "please", or a generic imperative aimed at another person in the room.
        - ready_to_act=true only if there is enough information to start planning now.
        - If the user is still mid-thought, asking the agent to wait, or has not finished the request, set ready_to_act=false.
        - Confidence must be 0 to 1.
        - Keep reason under 12 words.
        - If unsure, prefer addressed=false and ready_to_act=false.

        Examples:
        1. "Yeah that meeting was chaotic." => {"addressed":false,"ready_to_act":false,"confidence":0.95,"reason":"ambient conversation"}
        2. "Tom said the numbers were off yesterday." => {"addressed":false,"ready_to_act":false,"confidence":0.95,"reason":"third-person mention"}
        3. "Hey Tom, hold on, I'm still thinking." => {"addressed":true,"ready_to_act":false,"confidence":0.90,"reason":"addressed but incomplete"}
        4. "Agent Tom, summarize this into tasks." => {"addressed":true,"ready_to_act":true,"confidence":0.95,"reason":"clear direct request"}
        """

        if let screenContext = screenContext, !screenContext.isEmpty {
            prompt += """

            [Screen Context]
            The user currently has the following visible on their screen:
            \(screenContext)
            Use this to understand what the user is working on when interpreting their request.
            If the user says something like "help me with this" or "look at this", they likely refer to screen content.
            """
        }

        return prompt
    }

    private static func looksLikeThirdPersonTomReference(_ text: String) -> Bool {
        let patterns = [
            "tom said", "tom says", "tom mentioned", "tom told", "tom thinks",
            "tom thought", "tom wrote", "tom sent", "tom was", "tom did",
            "tom helped", "agent tom helped"
        ]
        return patterns.contains(where: { text.contains($0) })
    }

    static func containsExplicitAgentAddress(in text: String, wakeWords: [String]) -> Bool {
        if wakeWords.contains(where: { text.contains($0.lowercased()) }) {
            return true
        }

        let roleMarkers = [
            "secretary",
            "agent ",
            "agent,"
        ]
        return roleMarkers.contains(where: { text.contains($0) })
    }

    private static func containsWaitMarker(in text: String) -> Bool {
        let markers = [
            "do not do anything yet", "don't do anything yet", "not yet",
            "hold on", "still thinking", "still dictating", "wait a second",
            "wait for a second", "hang on"
        ]
        return markers.contains(where: { text.contains($0) })
    }

    private static func containsDirectRequestMarker(in text: String) -> Bool {
        let markers = [
            "can you", "could you", "would you", "please ", "summarize",
            "make a list", "draft", "turn this into", "turn it into",
            "create", "write", "handle that", "handle this", "plan this",
            "remind me", "help with this", "what do you think",
            "how do we", "how should we", "what should we do"
        ]
        return markers.contains(where: { text.contains($0) })
    }

    private static func containsIncompleteWakeWord(in text: String, wakeWords: [String]) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let trailingPunctuation = CharacterSet(charactersIn: " ,.!?:;")
        let normalized = trimmed.trimmingCharacters(in: trailingPunctuation)

        if containsDirectQuestionToAgent(in: normalized) {
            return false
        }

        return wakeWords.contains { wakeWord in
            let lowerWakeWord = wakeWord.lowercased()
            if normalized == lowerWakeWord {
                return true
            }

            guard normalized.hasSuffix(" " + lowerWakeWord) else {
                return false
            }

            let prefixEnd = normalized.index(normalized.endIndex, offsetBy: -(lowerWakeWord.count + 1))
            let prefix = normalized[..<prefixEnd].trimmingCharacters(in: .whitespacesAndNewlines)
            if prefix.isEmpty {
                return true
            }

            if prefix.contains(".") || prefix.contains("!") || prefix.contains("?") {
                return true
            }

            let fillerWords = Set(["uh", "um", "okay", "ok", "well", "so", "hey", "hi"])
            let tokens = prefix.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "." || $0 == "!" || $0 == "?" || $0 == ":" || $0 == ";" })
            return !tokens.isEmpty
                && tokens.count <= 3
                && tokens.allSatisfy { fillerWords.contains(String($0)) }
        }
    }

    private static func containsIncompleteDirectRequest(in text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"\b(can you|could you|would you)\s*$"#,
            #"\bplease\s*$"#,
            #"\b(agent tom|hey tom|tom)\s*,?\s*(can you|could you|would you|please)\s*$"#
        ]

        return patterns.contains { pattern in
            trimmed.range(of: pattern, options: .regularExpression) != nil
        }
    }

    private static func containsVagueMarker(in text: String) -> Bool {
        let markers = [
            "maybe", "later", "sometime", "eventually", "for now just",
            "not sure", "i think", "probably", "might", "could be"
        ]
        return markers.contains(where: { text.contains($0) })
    }

    private static func containsDirectQuestionToAgent(in text: String) -> Bool {
        let patterns = [
            "what do you think",
            "how do we",
            "how should we",
            "what should we do",
            "can you",
            "could you",
            "would you"
        ]
        return patterns.contains(where: { text.contains($0) })
    }
}
