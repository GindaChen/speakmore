import AppKit
import Carbon.HIToolbox

/// Pastes text into the frontmost application by copying to clipboard and simulating ⌘V.
enum PasteService {

    /// Paste the given text into the currently focused text field.
    /// - Parameter text: The text to paste
    static func paste(_ text: String) {
        guard !text.isEmpty else { return }

        // Copy text to pasteboard
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        // Small delay to let the pasteboard settle
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            simulatePaste()
        }
    }

    /// Simulates ⌘V keystroke using CGEvent
    private static func simulatePaste() {
        let source = CGEventSource(stateID: .hidSystemState)

        // Key code 9 = 'V'
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(9), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(9), keyDown: false) else {
            print("[PasteService] Failed to create CGEvent")
            return
        }

        // Add Command modifier
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}

