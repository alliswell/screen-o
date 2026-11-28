import AppKit

private final class CountdownView: NSView {
    var number = 3 { didSet { needsDisplay = true } }
    var onCancel: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onCancel?() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4)).fill()

        let digits: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 96, weight: .bold),
            .foregroundColor: NSColor.white,
        ]
        let text = "\(number)"
        let size = text.size(withAttributes: digits)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2 + 8), withAttributes: digits)

        let caption: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.75),
        ]
        let hint = "Click to cancel"
        let hintSize = hint.size(withAttributes: caption)
        hint.draw(at: NSPoint(x: bounds.midX - hintSize.width / 2, y: 30), withAttributes: caption)
    }
}

/// Big 3-2-1 in the middle of the screen before a recording starts.
@MainActor
final class Countdown {
    private var cancelled = false

    /// Returns false if the user clicked to cancel.
    func run(seconds: Int, on screen: NSScreen?) async -> Bool {
        guard seconds > 0 else { return true }
        cancelled = false

        let view = CountdownView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        view.onCancel = { [weak self] in self?.cancelled = true }
        let panel = FloatingPanel(size: view.frame.size)
        panel.isMovableByWindowBackground = false
        panel.contentView = view
        let area = (screen ?? NSScreen.main ?? NSScreen.screens[0]).frame
        panel.setFrameOrigin(NSPoint(x: area.midX - 100, y: area.midY - 100))
        panel.orderFrontRegardless()

        for remaining in stride(from: seconds, through: 1, by: -1) {
            view.number = remaining
            for _ in 0..<10 where !cancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if cancelled { break }
        }

        panel.orderOut(nil)
        try? await Task.sleep(nanoseconds: 150_000_000)   // let it leave the screen before capture starts
        return !cancelled
    }
}
