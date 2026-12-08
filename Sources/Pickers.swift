import AppKit

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Full-screen overlay for dragging out an area, or clicking a window or a display, to record.
final class PickerView: NSView {
    enum Kind { case area, window, screen }
    enum Outcome {
        case area(CGRect)          // global Core Graphics coordinates
        case window(CGWindowID, CGRect)   // id and its frame, global Core Graphics coordinates
        case screen(CGDirectDisplayID, CGRect)   // display and its frame, global Core Graphics coordinates
        case cancelled
    }

    struct Candidate {
        let id: CGWindowID
        let bounds: CGRect         // global Core Graphics coordinates
        let name: String           // "App — Window title"
    }

    var kind = Kind.area
    var screenFrame = NSRect.zero  // global Cocoa coordinates
    var displayID: CGDirectDisplayID = 0
    var displayName = ""
    var candidates: [Candidate] = []
    var finish: ((Outcome) -> Void)?

    private var dragStart: NSPoint?
    private var selection: NSRect?
    private var hovered: Candidate?
    private var pointerInside = false   // display picking: the pointer is on this display

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: kind == .area ? .crosshair : .pointingHand)
    }

    // MARK: Coordinates

    private func viewRect(fromCG rect: CGRect) -> NSRect {
        NSRect(x: rect.minX - screenFrame.minX,
               y: NSScreen.primaryHeight - rect.maxY - screenFrame.minY,
               width: rect.width, height: rect.height)
    }

    private func cgRect(fromView rect: NSRect) -> CGRect {
        CGRect(x: rect.minX + screenFrame.minX,
               y: NSScreen.primaryHeight - (rect.maxY + screenFrame.minY),
               width: rect.width, height: rect.height)
    }

    // MARK: Events

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish?(.cancelled) } else { super.keyDown(with: event) }
    }

    override func mouseEntered(with event: NSEvent) { updatePointerInside() }
    override func mouseExited(with event: NSEvent) { updatePointerInside() }

    func updatePointerInside() {
        let inside = screenFrame.contains(NSEvent.mouseLocation)
        if inside != pointerInside {
            pointerInside = inside
            needsDisplay = true
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if kind == .screen { updatePointerInside() }
        guard kind == .window else { return }
        let mouse = NSEvent.mouseLocation
        let point = CGPoint(x: mouse.x, y: NSScreen.primaryHeight - mouse.y)
        let hit = candidates.first { $0.bounds.contains(point) }
        if hit?.id != hovered?.id {
            hovered = hit
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        switch kind {
        case .window:
            mouseMoved(with: event)
            if let hovered { finish?(.window(hovered.id, hovered.bounds)) }
        case .screen:
            finish?(.screen(displayID, cgRect(fromView: bounds)))
        case .area:
            dragStart = convert(event.locationInWindow, from: nil)
            selection = nil
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard kind == .area, let start = dragStart else { return }
        let now = convert(event.locationInWindow, from: nil)
        selection = NSRect(x: min(start.x, now.x), y: min(start.y, now.y),
                           width: abs(now.x - start.x), height: abs(now.y - start.y))
            .intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard kind == .area else { return }
        dragStart = nil
        if let selection, selection.width >= 40, selection.height >= 40 {
            finish?(.area(cgRect(fromView: selection.integral)))
        } else {
            selection = nil
            needsDisplay = true
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        if kind == .screen {
            drawScreenChoice()
            return
        }
        NSColor.black.withAlphaComponent(kind == .area ? 0.35 : 0.2).setFill()
        bounds.fill()

        let highlight: NSRect?
        switch kind {
        case .area: highlight = selection
        case .window: highlight = hovered.map { viewRect(fromCG: $0.bounds).intersection(bounds) }
        case .screen: highlight = nil
        }

        if let rect = highlight, !rect.isEmpty {
            NSColor.clear.setFill()
            rect.fill(using: .copy)
            if kind == .window {
                NSColor.controlAccentColor.withAlphaComponent(0.18).setFill()
                rect.fill()
            }
            let outline = NSBezierPath(rect: rect.insetBy(dx: 1, dy: 1))
            outline.lineWidth = 2
            if kind == .area { outline.setLineDash([6, 4], count: 2, phase: 0) }
            (kind == .area ? NSColor.white : NSColor.controlAccentColor).setStroke()
            outline.stroke()
            if kind == .window, let hovered { drawName(hovered.name, in: rect) }
        }

        drawHint(kind == .area ? "Drag to choose an area to record  ·  Esc to cancel"
                               : "Click a window to record it  ·  Esc to cancel")
    }

    /// Display picking: the display under the pointer is shown clearly with an outline, the others dimmed.
    private func drawScreenChoice() {
        NSColor.black.withAlphaComponent(pointerInside ? 0.08 : 0.5).setFill()
        bounds.fill()
        if pointerInside {
            let outline = NSBezierPath(rect: bounds.insetBy(dx: 3, dy: 3))
            outline.lineWidth = 6
            NSColor.controlAccentColor.setStroke()
            outline.stroke()
            drawName("Record \(displayName)", in: bounds)
        } else {
            drawName(displayName, in: bounds)
        }
        drawHint("Click the display to record  ·  Esc to cancel")
    }

    /// Label naming the window under the pointer, centred on it.
    private func drawName(_ name: String, in rect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        var text = name
        let limit = max(120, rect.width - 60)
        while text.count > 4, text.size(withAttributes: attributes).width > limit {
            text = String(text.dropLast(2)).trimmingCharacters(in: .whitespaces) + "…"
        }
        let size = text.size(withAttributes: attributes)
        let box = NSRect(x: rect.midX - size.width / 2 - 14, y: rect.midY - size.height / 2 - 8,
                         width: size.width + 28, height: size.height + 16)
        (kind == .screen && !pointerInside ? NSColor.black.withAlphaComponent(0.6) : NSColor.controlAccentColor).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        text.draw(at: NSPoint(x: box.minX + 14, y: box.minY + 8), withAttributes: attributes)
    }

    private func drawHint(_ text: String) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 17, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attributes)
        let box = NSRect(x: bounds.midX - size.width / 2 - 18, y: bounds.maxY - 110,
                         width: size.width + 36, height: size.height + 18)
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        text.draw(at: NSPoint(x: box.minX + 18, y: box.minY + 9), withAttributes: attributes)
    }
}

@MainActor
enum OverlayPicker {
    private static var overlays: [NSWindow] = []

    static func pickArea(completion: @escaping (CGRect?) -> Void) {
        present(.area) { outcome in
            if case .area(let rect) = outcome { completion(rect) } else { completion(nil) }
        }
    }

    static func pickWindow(completion: @escaping ((id: CGWindowID, frame: CGRect)?) -> Void) {
        present(.window) { outcome in
            if case .window(let id, let frame) = outcome { completion((id, frame)) } else { completion(nil) }
        }
    }

    static func pickScreen(completion: @escaping ((id: CGDirectDisplayID, frame: CGRect)?) -> Void) {
        present(.screen) { outcome in
            if case .screen(let id, let frame) = outcome { completion((id, frame)) } else { completion(nil) }
        }
    }

    private static func present(_ kind: PickerView.Kind, done: @escaping (PickerView.Outcome) -> Void) {
        dismiss()
        let candidates = kind == .window ? windowCandidates() : []
        for screen in NSScreen.screens {
            let window = OverlayWindow(contentRect: screen.frame, styleMask: .borderless,
                                       backing: .buffered, defer: false)
            window.level = .screenSaver
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let view = PickerView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.kind = kind
            view.screenFrame = screen.frame
            view.displayID = screen.displayID
            view.displayName = screen.localizedName
            view.candidates = candidates
            view.finish = { outcome in
                dismiss()
                done(outcome)
            }
            window.contentView = view
            window.setFrame(screen.frame, display: true)
            overlays.append(window)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            view.updatePointerInside()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private static func dismiss() {
        overlays.forEach { $0.orderOut(nil) }
        overlays = []
    }

    /// Ordinary on-screen windows from other apps, front to back.
    private static func windowCandidates() -> [PickerView.Candidate] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let ownPID = Int(ProcessInfo.processInfo.processIdentifier)

        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? Int) != ownPID,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let number = info[kCGWindowNumber as String] as? Int,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary),
                  bounds.width >= 80, bounds.height >= 80
            else { return nil }
            let app = info[kCGWindowOwnerName as String] as? String ?? "Window"
            let title = info[kCGWindowName as String] as? String ?? ""
            let name = title.isEmpty || title == app ? app : "\(app) — \(title)"
            return PickerView.Candidate(id: CGWindowID(number), bounds: bounds, name: name)
        }
    }
}
