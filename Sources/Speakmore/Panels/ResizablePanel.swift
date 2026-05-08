import AppKit

/// Custom NSPanel subclass that supports trackpad pinch-to-resize.
/// Overrides `magnify(with:)` at the AppKit level — more reliable
/// than SwiftUI's MagnifyGesture on floating panels.
final class ResizablePanel: NSPanel {

    // Allow text fields and other controls to receive keyboard input
    // even though the panel uses .nonactivatingPanel style.
    override var canBecomeKey: Bool { true }

    override func magnify(with event: NSEvent) {
        let scale = event.magnification
        let currentFrame = self.frame

        // Scale proportionally, clamped to min/max
        let newW = max(minSize.width, min(maxSize.width, currentFrame.width * (1 + scale)))
        let newH = max(minSize.height, min(maxSize.height, currentFrame.height * (1 + scale)))

        // Anchor at top-left (macOS coordinates: origin is bottom-left, so keep maxY fixed)
        let newX = currentFrame.origin.x
        let newY = currentFrame.maxY - newH

        setFrame(NSRect(x: newX, y: newY, width: newW, height: newH), display: true, animate: false)
    }
}
