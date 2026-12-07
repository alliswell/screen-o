import AppKit

/// Flashes a ring on screen wherever the mouse is clicked, so clicks show up in the recording.
/// (ScreenCaptureKit has its own switch for this, but it doesn't reliably draw anything.)
@MainActor
final class ClickHighlighter {
    private var monitors: [Any] = []
    private var rings: [NSPanel] = []
    private static let size: CGFloat = 64

    func start() {
        guard monitors.isEmpty else { return }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // Clicks in other apps arrive on the global monitor, clicks on Screen-o's own controls on the local one.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            Task { @MainActor in self?.flash(at: NSEvent.mouseLocation) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            Task { @MainActor in self?.flash(at: NSEvent.mouseLocation) }
            return event
        }) { monitors.append(local) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    /// `point` is in Cocoa screen coordinates.
    func flash(at point: NSPoint) {
        let size = Self.size
        let panel = NSPanel(contentRect: NSRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let view = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.wantsLayer = true
        let ring = CAShapeLayer()
        ring.frame = view.bounds
        ring.path = CGPath(ellipseIn: view.bounds.insetBy(dx: 4, dy: 4), transform: nil)
        ring.fillColor = NSColor.systemYellow.withAlphaComponent(0.35).cgColor
        ring.strokeColor = NSColor.systemYellow.cgColor
        ring.lineWidth = 3
        view.layer?.addSublayer(ring)
        panel.contentView = view

        let duration = 0.45
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.35
        grow.toValue = 1
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.45, 1]
        let both = CAAnimationGroup()
        both.animations = [grow, fade]
        both.duration = duration
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.opacity = 0
        ring.add(both, forKey: "click")

        rings.append(panel)
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) { [weak self] in
            panel.orderOut(nil)
            self?.rings.removeAll { $0 === panel }
        }
    }
}
