import Foundation

/// Intent classification, continuation handling, and fallback behavior.
extension SecretaryService {
    static func parseIntentDecision(from responseText: String) -> SecretaryIntentDecision? {
        SecretaryIntentClassifier.parseDecision(from: responseText)
    }

    func ruleBasedIntentDecision(
        triggerText: String,
        context: String,
        continuationActive: Bool = false
    ) -> SecretaryIntentDecision? {
        SecretaryIntentClassifier.ruleBasedDecision(
            triggerText: triggerText,
            context: context,
            wakeWords: wakeWords,
            continuationActive: continuationActive
        )
    }

    func normalizedIntentDecision(
        _ decision: SecretaryIntentDecision,
        triggerText: String,
        continuationActive: Bool = false
    ) -> SecretaryIntentDecision {
        SecretaryIntentClassifier.normalize(
            decision,
            triggerText: triggerText,
            wakeWords: wakeWords,
            continuationActive: continuationActive
        )
    }

    var isAddressedContinuationActive: Bool {
        guard hasPendingAddressedContinuation,
              let deadline = pendingAddressedContinuationDeadline else {
            return false
        }
        return deadline > Date()
    }

    func containsExplicitAgentAddress(_ text: String) -> Bool {
        SecretaryIntentClassifier.containsExplicitAgentAddress(
            in: text.lowercased(),
            wakeWords: wakeWords
        )
    }

    func checkIntent(triggerText: String) {
        let words = wakeWords.joined(separator: ", ")
        let context = currentIntentContext()
        let continuationActive = isAddressedContinuationActive
        print("[Secretary:Intent] Checking intent for: \"\(triggerText.prefix(80))\"")
        print("[Secretary:Intent] Wake words: \(words)")

        if let ruleDecision = ruleBasedIntentDecision(
            triggerText: triggerText,
            context: context,
            continuationActive: continuationActive
        ) {
            let normalizedDecision = normalizedIntentDecision(
                ruleDecision,
                triggerText: triggerText,
                continuationActive: continuationActive
            )
            print("[Secretary:Intent] Rule-based decision → addressed=\(normalizedDecision.addressed) ready=\(normalizedDecision.readyToAct) confidence=\(normalizedDecision.confidence)")
            DispatchQueue.main.async {
                self.applyIntentDecision(normalizedDecision, triggerText: triggerText)
            }
            return
        }

        // Digital Twin: capture screen context before LLM intent classification
        Task {
            let screenText = await ScreenContextService.captureScreenContext()
            await MainActor.run { self.lastScreenContext = screenText }
            if let screen = screenText {
                print("[Secretary:Intent] Screen context captured (\(screen.count) chars)")
            }

            callChatJimmyIntent(
                triggerText: triggerText,
                context: context,
                wakeWords: words,
                screenContext: screenText
            ) { [weak self] decision in
                guard let self = self else { return }
                let normalizedDecision = self.normalizedIntentDecision(
                    decision,
                    triggerText: triggerText,
                    continuationActive: continuationActive
                )
                print("[Secretary:Intent] Result → addressed=\(normalizedDecision.addressed) ready=\(normalizedDecision.readyToAct) confidence=\(normalizedDecision.confidence) threshold=\(SecretaryService.intentThreshold)")
                DispatchQueue.main.async {
                    self.applyIntentDecision(normalizedDecision, triggerText: triggerText)
                }
            }
        }
    }

    func applyIntentDecision(_ decision: SecretaryIntentDecision, triggerText: String) {
        lastIntentDecision = decision
        if decision.addressed {
            if hasPendingAddressedContinuation
                && !containsExplicitAgentAddress(triggerText)
                && !lastAddressedText.isEmpty {
                lastAddressedText += " " + triggerText
            } else {
                lastAddressedText = triggerText
            }
        }

        if decision.addressed && !decision.readyToAct {
            hasPendingAddressedContinuation = true
            pendingAddressedContinuationDeadline = Date().addingTimeInterval(addressedContinuationWindow)
        } else if decision.readyToAct || !decision.addressed {
            hasPendingAddressedContinuation = false
            pendingAddressedContinuationDeadline = nil
        }

        if decision.addressed
            && decision.readyToAct
            && decision.confidence >= SecretaryService.intentThreshold {
            if SecretaryService.effectivePlanningApiKey.isEmpty {
                let providerLabel: String
                switch SecretaryService.planningProvider {
                case "openai-compatible": providerLabel = "an OpenAI-compatible"
                case "chatjimmy": providerLabel = "a ChatJimmy"
                default: providerLabel = "an Anthropic"
                }
                planningOutput = "Intent recognized, but planning requires \(providerLabel) API key."
                agentState = .listening
                print("[Secretary:Intent] ✅ Recognized, but planning key is missing")
            } else {
                print("[Secretary:Intent] ✅ Threshold met — triggering planning")
                triggerPlanning()
            }
        } else {
            agentState = .listening
            print("[Secretary:Intent] ❌ Not ready to act yet")
        }
    }

    func callChatJimmyIntent(
        triggerText: String,
        context: String,
        wakeWords: String,
        screenContext: String? = nil,
        completion: @escaping (_ decision: SecretaryIntentDecision) -> Void
    ) {
        let endpoint = PolishService.endpoint
        let model = PolishService.model
        print("[Secretary:Intent] → POST \(endpoint) (model: \(model))")
        guard let url = URL(string: endpoint) else {
            print("[Secretary:Intent] Invalid endpoint URL — falling back to string match")
            stringMatchFallback(text: triggerText, completion: completion)
            return
        }

        let prompt = SecretaryIntentClassifier.buildPrompt(
            triggerText: triggerText,
            context: context,
            wakeWords: wakeWords,
            screenContext: screenContext
        )
        print("[Secretary:Intent] Prompt:\n\(prompt)")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 5

        let body: [String: Any] = [
            "messages": [["role": "user", "content": prompt]],
            "chatOptions": ["selectedModel": model]
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            print("[Secretary:Intent] Failed to serialize request body — falling back")
            stringMatchFallback(text: triggerText, completion: completion)
            return
        }
        request.httpBody = bodyData
        if let bodyStr = String(data: bodyData, encoding: .utf8) {
            print("[Secretary:Intent] Request body: \(bodyStr)")
        }

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                print("[Secretary:Intent] Network error: \(error.localizedDescription)")
            }
            if let httpResp = response as? HTTPURLResponse {
                print("[Secretary:Intent] HTTP status: \(httpResp.statusCode)")
            }

            guard error == nil,
                  let data = data,
                  let httpResp = response as? HTTPURLResponse,
                  httpResp.statusCode == 200,
                  var responseText = String(data: data, encoding: .utf8) else {
                print("[Secretary:Intent] Bad response — falling back to string match")
                self.stringMatchFallback(text: triggerText, completion: completion)
                return
            }

            print("[Secretary:Intent] Raw response: \(responseText.prefix(200))")
            if let statsIdx = responseText.range(of: "<|stats|>") {
                responseText = String(responseText[..<statsIdx.lowerBound])
                print("[Secretary:Intent] Stripped <|stats|>, clean response: \(responseText.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            print("[Secretary:Intent] Parsing JSON: \(responseText.trimmingCharacters(in: .whitespacesAndNewlines))")
            if let decision = Self.parseIntentDecision(from: responseText) {
                print("[Secretary:Intent] Parsed → addressed=\(decision.addressed) ready=\(decision.readyToAct) confidence=\(decision.confidence)")
                completion(decision)
            } else {
                print("[Secretary:Intent] JSON parse failed — falling back to string match")
                self.stringMatchFallback(text: triggerText, completion: completion)
            }
        }.resume()
    }

    func stringMatchFallback(
        text: String,
        completion: @escaping (SecretaryIntentDecision) -> Void
    ) {
        let lower = text.lowercased()
        let matched = wakeWords.contains(where: { lower.contains($0.lowercased()) })
        completion(
            SecretaryIntentDecision(
                addressed: matched,
                readyToAct: matched,
                confidence: matched ? 1.0 : 0.0,
                reason: matched ? "Wake word fallback matched" : "No wake word matched"
            )
        )
    }
}
