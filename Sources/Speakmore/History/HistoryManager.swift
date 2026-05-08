import Foundation
import Observation
import AppKit


/// A single dictation session stored in `data/recordings/{timestamp}/`.
///
/// Folder contents:
/// - `recording.raw`   — raw 16kHz mono s16le PCM
/// - `recording.wav`   — converted WAV (pure-Swift header)
/// - `recording.m4a`   — compressed AAC (via AVFoundation)
/// - `transcript.txt`  — original STT transcript
/// - `polished.txt`    — LM-polished text (optional)
/// - `llm-log.txt`     — full LLM query log (optional)
struct DictationSession: Identifiable, Comparable {
    let id: String          // folder name = timestamp (e.g. "2026-03-06_23-37-23")
    let date: Date
    let transcript: String
    let polishedText: String?
    let logText: String?
    let wavPath: String?    // .wav or .m4a (any playable format)
    let rawPath: String?
    let folderPath: String

    /// Best available audio file path (.wav/.m4a preferred, .raw fallback)
    var audioPath: String? { wavPath ?? rawPath }
    var hasAudio: Bool { audioPath != nil }

    var preview: String {
        let text = polishedText ?? transcript
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 100 { return trimmed }
        return String(trimmed.prefix(100)) + "…"
    }

    var duration: String? {
        // Try WAV first (has 44-byte header)
        if let wav = wavPath,
           let attrs = try? FileManager.default.attributesOfItem(atPath: wav),
           let size = attrs[.size] as? Int {
            let secs = max(0, (size - 44)) / 32000
            if secs < 60 { return "\(secs)s" }
            return "\(secs / 60)m \(secs % 60)s"
        }
        // Fallback to raw (no header)
        if let raw = rawPath,
           let attrs = try? FileManager.default.attributesOfItem(atPath: raw),
           let size = attrs[.size] as? Int {
            let secs = max(0, size / 32000)
            if secs < 60 { return "\(secs)s" }
            return "\(secs / 60)m \(secs % 60)s"
        }
        return nil
    }

    var wordCount: Int {
        transcript.split(separator: " ").count
    }

    /// True if this session was cancelled or disconnected (placeholder transcript).
    var isCancelled: Bool {
        transcript.hasPrefix("[")
    }

    static func < (lhs: DictationSession, rhs: DictationSession) -> Bool {
        lhs.date > rhs.date
    }
}

/// Scans `data/recordings/` for session folders.
@Observable
final class HistoryManager {
    var sessions: [DictationSession] = []

    var groupedByDay: [(String, [DictationSession])] {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        let grouped = Dictionary(grouping: sessions) { formatter.string(from: $0.date) }
        return grouped.sorted { a, b in
            guard let da = a.value.first?.date, let db = b.value.first?.date else { return false }
            return da > db
        }
    }

    private let recordingsDir: String

    init() {
        recordingsDir = DataDirectory.recordings
    }

    func refresh() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: recordingsDir) else {
            sessions = []
            return
        }

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"

        var result: [DictationSession] = []

        for entry in entries {
            let folderPath = "\(recordingsDir)/\(entry)"
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: folderPath, isDirectory: &isDir), isDir.boolValue else {
                continue
            }

            // Read transcript (may be real text, a placeholder, or missing)
            let txtPath = "\(folderPath)/transcript.txt"
            let wavPath = "\(folderPath)/recording.wav"
            let m4aPath = "\(folderPath)/recording.m4a"
            let wavExists = fm.fileExists(atPath: wavPath)
            let m4aExists = fm.fileExists(atPath: m4aPath)
            let rawExists = fm.fileExists(atPath: "\(folderPath)/recording.raw")

            // Best playable audio: .m4a > .wav
            let playablePath: String? = m4aExists ? m4aPath : (wavExists ? wavPath : nil)

            let transcript: String
            if let t = try? String(contentsOfFile: txtPath, encoding: .utf8),
               !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                transcript = t
            } else if playablePath != nil || rawExists {
                // Audio exists but no transcript — show as cancelled
                transcript = "[No transcript]"
            } else {
                // Empty folder with no audio and no transcript — skip
                continue
            }

            let date = dateFormatter.date(from: entry) ?? Date()

            let polished: String? = {
                guard let t = try? String(contentsOfFile: "\(folderPath)/polished.txt", encoding: .utf8),
                      !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return t
            }()

            let log: String? = try? String(contentsOfFile: "\(folderPath)/llm-log.txt", encoding: .utf8)

            result.append(DictationSession(
                id: entry,
                date: date,
                transcript: transcript,
                polishedText: polished,
                logText: log,
                wavPath: playablePath,
                rawPath: rawExists ? "\(folderPath)/recording.raw" : nil,
                folderPath: folderPath
            ))
        }

        sessions = result.sorted()
    }

    func delete(_ session: DictationSession) {
        try? FileManager.default.removeItem(atPath: session.folderPath)
        refresh()
    }

    func deleteAll() {
        for session in sessions { delete(session) }
    }

    func copyTranscript(_ session: DictationSession) {
        let text = session.polishedText ?? session.transcript
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func repolish(_ session: DictationSession, templateManager: TemplateManager, completion: @escaping () -> Void) {
        guard let template = templateManager.selected else { completion(); return }

        let logPath = "\(session.folderPath)/llm-log.txt"

        PolishService.polish(
            transcript: session.transcript,
            template: template,
            logPath: logPath,
            onChunk: { _ in },
            completion: { [weak self] result in
                if case .success(let polished) = result {
                    let polishedPath = "\(session.folderPath)/polished.txt"
                    try? polished.write(toFile: polishedPath, atomically: true, encoding: .utf8)
                    print("[HistoryManager] Re-polished \(session.id)")
                }
                self?.refresh()
                completion()
            }
        )
    }

    // MARK: - Audio Conversion

    /// Ensure a WAV file exists for the session (convert from .raw if needed).
    /// Calls completion with the .wav path on success, nil on failure.
    func ensureWav(for session: DictationSession, completion: @escaping (String?) -> Void) {
        // Already have WAV
        if let wav = session.wavPath {
            print("[HistoryManager] ensureWav: already have WAV at \(wav)")
            completion(wav)
            return
        }
        // Need to convert from raw
        guard let rawPath = session.rawPath else {
            print("[HistoryManager] ensureWav: no rawPath for session \(session.id)")
            completion(nil)
            return
        }

        let wavPath = "\(session.folderPath)/recording.wav"
        print("[HistoryManager] ensureWav: converting \(rawPath) → \(wavPath)")

        DispatchQueue.global(qos: .userInitiated).async {
            guard let pcmData = try? Data(contentsOf: URL(fileURLWithPath: rawPath)) else {
                print("[HistoryManager] ensureWav: ERROR — failed to read \(rawPath)")
                DispatchQueue.main.async { completion(nil) }
                return
            }
            guard !pcmData.isEmpty else {
                print("[HistoryManager] ensureWav: ERROR — raw file is empty")
                DispatchQueue.main.async { completion(nil) }
                return
            }

            print("[HistoryManager] ensureWav: raw file = \(pcmData.count) bytes (~\(pcmData.count / 32000)s)")
            let wavData = AudioCaptureManager.createWAV(from: pcmData)
            do {
                try wavData.write(to: URL(fileURLWithPath: wavPath))
                print("[HistoryManager] ensureWav: SUCCESS — \(wavPath) (\(wavData.count / 1024)KB)")
                DispatchQueue.main.async { completion(wavPath) }
            } catch {
                print("[HistoryManager] ensureWav: WRITE ERROR — \(error)")
                DispatchQueue.main.async { completion(nil) }
            }
        }
    }

    // MARK: - Re-transcribe

    /// Re-transcribe the session's audio via the OpenAI-compatible STT endpoint.
    func retranscribe(_ session: DictationSession, apiKey: String, language: String?, completion: @escaping (Result<String, Error>) -> Void) {
        // First ensure we have a WAV
        ensureWav(for: session) { [weak self] wavPath in
            guard let wavPath = wavPath else {
                completion(.failure(NSError(domain: "HistoryManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "No audio available"])))
                return
            }
            let fileURL = URL(fileURLWithPath: wavPath)
            let service = FileTranscriptionService()
            service.transcribe(
                fileURL: fileURL,
                apiKey: apiKey,
                language: language,
                onProgress: { msg in print("[HistoryManager] Retranscribe: \(msg)") },
                completion: { result in
                    switch result {
                    case .success(let text):
                        let txtPath = "\(session.folderPath)/transcript.txt"
                        try? text.write(toFile: txtPath, atomically: true, encoding: .utf8)
                        print("[HistoryManager] Re-transcribed \(session.id)")
                        self?.refresh()
                        completion(.success(text))
                    case .failure(let err):
                        completion(.failure(err))
                    }
                }
            )
        }
    }

    // MARK: - Batch Operations

    /// Sessions that have .raw but no .wav
    var rawOnlySessions: [DictationSession] {
        sessions.filter { $0.rawPath != nil && $0.wavPath == nil }
    }

    /// Convert all .raw-only sessions to .wav. Runs sequentially on a background queue.
    /// - Parameters:
    ///   - onProgress: Called on main thread with (completed, total) after each conversion
    ///   - completion: Called on main thread when all done
    func ensureAllWav(onProgress: @escaping (Int, Int) -> Void, completion: @escaping () -> Void) {
        let toConvert = rawOnlySessions
        guard !toConvert.isEmpty else {
            completion()
            return
        }
        let total = toConvert.count
        print("[HistoryManager] Batch converting \(total) raw files to WAV...")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for (index, session) in toConvert.enumerated() {
                guard let rawPath = session.rawPath else { continue }
                let wavPath = "\(session.folderPath)/recording.wav"

                if let pcmData = try? Data(contentsOf: URL(fileURLWithPath: rawPath)),
                   !pcmData.isEmpty {
                    let wavData = AudioCaptureManager.createWAV(from: pcmData)
                    try? wavData.write(to: URL(fileURLWithPath: wavPath))
                    print("[HistoryManager] Batch [\(index + 1)/\(total)] → \(session.id)")
                }

                DispatchQueue.main.async {
                    onProgress(index + 1, total)
                }
            }
            DispatchQueue.main.async {
                self?.refresh()
                print("[HistoryManager] Batch conversion complete (\(total) files)")
                completion()
            }
        }
    }
}
