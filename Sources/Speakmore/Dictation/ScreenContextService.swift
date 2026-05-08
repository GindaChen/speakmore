import Foundation
import AppKit
import Vision

/// Captures the active window and runs Apple Vision OCR to extract on-screen text.
/// The screenshot is processed in-memory and immediately discarded — never stored or uploaded.
enum ScreenContextService {

    /// Capture the frontmost window and return OCR-extracted text.
    /// Returns `nil` if screen capture fails or no text is recognized.
    static func captureScreenContext() async -> String? {
        // Get the frontmost app's window
        guard let image = captureActiveWindow() else {
            print("[ScreenContext] Failed to capture active window")
            return nil
        }

        do {
            let text = try await recognizeText(in: image)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                print("[ScreenContext] No text recognized on screen")
                return nil
            }
            // Limit to ~2000 chars to avoid bloating the prompt
            let limited = String(trimmed.prefix(2000))
            print("[ScreenContext] Extracted \(limited.count) chars from screen")
            return limited
        } catch {
            print("[ScreenContext] OCR error: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Private

    /// Capture the frontmost window as a CGImage using CGWindowListCreateImage.
    private static func captureActiveWindow() -> CGImage? {
        // Get the frontmost app (excluding our own app)
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.bundleIdentifier != Bundle.main.bundleIdentifier else {
            // If we are the frontmost, try getting the screen instead
            return CGWindowListCreateImage(
                CGRect.null,
                .optionOnScreenOnly,
                kCGNullWindowID,
                [.bestResolution, .boundsIgnoreFraming]
            )
        }

        // Find the window belonging to the frontmost app
        let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []

        let pid = frontApp.processIdentifier
        let targetWindow = windowList.first { info in
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int else {
                return false
            }
            return ownerPID == pid && layer == 0
        }

        if let windowID = targetWindow?[kCGWindowNumber as String] as? CGWindowID {
            // Capture just that window
            return CGWindowListCreateImage(
                .null,
                .optionIncludingWindow,
                windowID,
                [.bestResolution, .boundsIgnoreFraming]
            )
        }

        // Fallback: capture the entire screen
        return CGWindowListCreateImage(
            .null,
            .optionOnScreenOnly,
            kCGNullWindowID,
            [.bestResolution, .boundsIgnoreFraming]
        )
    }

    /// Run Apple Vision text recognition on a CGImage.
    private static func recognizeText(in image: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                if let error = error {
                    continuation.resume(throwing: error)
                    return
                }

                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                let lines = observations.compactMap { observation in
                    observation.topCandidates(1).first?.string
                }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }

            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
