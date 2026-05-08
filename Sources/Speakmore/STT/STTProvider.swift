import Foundation

/// Enum for selecting which STT provider to use.
enum STTProviderType: String, CaseIterable, Identifiable {
    case elevenLabs = "ElevenLabs"
    case openAICompatible = "OpenAI-Compatible"

    var id: String { rawValue }

    var description: String {
        switch self {
        case .elevenLabs: return "Realtime streaming via WebSocket"
        case .openAICompatible: return "Record → upload → transcribe (Whisper API)"
        }
    }
}

/// Protocol that all STT backends must conform to.
protocol STTProvider: AnyObject {
    var onSessionStarted: (() -> Void)? { get set }
    var onPartialTranscript: ((String) -> Void)? { get set }
    var onCommittedTranscript: ((String) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    var onDisconnected: (() -> Void)? { get set }

    func connect(apiKey: String, language: String?)
    func disconnect()
    func sendAudioChunk(_ base64Audio: String)
    func sendCommit()
}
