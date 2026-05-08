import Foundation
import Observation

/// Observable store for transcript state — drives the UI.
@Observable
final class TranscriptStore {
    /// The current partial (interim) transcript text
    var partialText: String = ""

    /// All committed transcript segments
    var committedSegments: [String] = []

    /// Full transcript (all committed + current partial)
    var fullTranscript: String {
        let committed = committedSegments.joined(separator: " ")
        if partialText.isEmpty {
            return committed
        }
        return committed.isEmpty ? partialText : committed + " " + partialText
    }

    /// Display text for the overlay (shows live feedback)
    var displayText: String {
        fullTranscript.isEmpty ? "Listening..." : fullTranscript
    }

    /// Final text for pasting (committed only)
    var finalText: String {
        committedSegments.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func appendCommitted(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        committedSegments.append(trimmed)
        partialText = ""
    }

    func updatePartial(_ text: String) {
        partialText = text
    }

    func reset() {
        partialText = ""
        committedSegments = []
    }
}
