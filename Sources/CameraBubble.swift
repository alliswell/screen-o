import AVFoundation
import AppKit

enum BubbleSize: String, CaseIterable {
    case small, medium, large, huge

    /// Limits of the size slider.
    static let range: ClosedRange<Double> = 100...420

    var points: CGFloat {
        switch self {
        case .small: return 130
        case .medium: return 180
        case .large: return 260
        case .huge: return 380
        }
    }

    var label: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        case .huge: return "Extra Large"
        }
    }
}

enum BubbleShape: String, CaseIterable {
    case circle, rounded, square

    var label: String {
        switch self {
        case .circle: return "Circle"
        case .rounded: return "Rounded Square"
        case .square: return "Square"
        }
    }
}

/// Decorative frames drawn around the camera.
enum BubbleStyle: String, CaseIterable {
    case plain, window, instant, neon

    var label: String {
        switch self {
        case .plain: return "Plain"
        case .window: return "Retro Camera Window"
        case .instant: return "Instant Photo"
        case .neon: return "Neon Ring"
        }
    }
}

/// Draggable camera preview that floats on screen so it lands in the recording.
final class BubbleView: NSView {
    let previewLayer: AVCaptureVideoPreviewLayer
    private let chromeLayer = CALayer()
    private let maskLayer = CAShapeLayer()
    private let ringLayer = CAShapeLayer()
    private var dragStartMouse = NSPoint.zero
    private var dragStartOrigin = NSPoint.zero
    private var dragged = false

    var style = BubbleStyle.plain { didSet { refresh() } }
    var shape = BubbleShape.circle { didSet { refresh() } }
    var showsBorder = true { didSet { refresh() } }
    /// Filling the screen: no frame, no rounding, no dragging.
    var expanded = false { didSet { refresh() } }
    var snapsToCorners = false
    var menuProvider: (() -> NSMenu)?
    var onDoubleClick: (() -> Void)?
    var onMoved: (() -> Void)?

    private static let titleBar: CGFloat = 22
    private static let toolbar: CGFloat = 38
    private static let neonPad: CGFloat = 18

    /// Overall size of the bubble for a style, where `side` is the height of the video.
    static func frameSize(for style: BubbleStyle, side: CGFloat) -> NSSize {
        switch style {
        case .plain:
            return NSSize(width: side, height: side)
        case .window:
            return NSSize(width: (side * 4 / 3).rounded(), height: side + titleBar + toolbar)
        case .instant:
            let margin = (side * 0.07).rounded()
            return NSSize(width: side + 2 * margin, height: side + margin + (side * 0.26).rounded())
        case .neon:
            return NSSize(width: side + 2 * neonPad, height: side + 2 * neonPad)
        }
    }

    init(session: AVCaptureSession, size: CGFloat) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))

        // Layer-hosting view: the layer must be assigned before wantsLayer.
        let root = CALayer()
        layer = root
        wantsLayer = true

        root.addSublayer(chromeLayer)
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.mask = maskLayer          // this is what crops the video to the frame shape
        root.addSublayer(previewLayer)

        ringLayer.fillColor = nil
        ringLayer.strokeColor = NSColor.white.withAlphaComponent(0.95).cgColor
        ringLayer.lineWidth = 3
        root.addSublayer(ringLayer)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        refresh()
    }

    /// Where the video sits inside the frame.
    private var videoRect: NSRect {
        if expanded { return bounds }
        switch style {
        case .plain:
            return bounds
        case .window:
            return NSRect(x: 0, y: Self.toolbar, width: bounds.width, height: bounds.height - Self.toolbar - Self.titleBar)
        case .instant:
            let side = (bounds.width / 1.14).rounded()
            let margin = (bounds.width - side) / 2
            return NSRect(x: margin, y: bounds.height - margin - side, width: side, height: side)
        case .neon:
            return bounds.insetBy(dx: Self.neonPad, dy: Self.neonPad)
        }
    }

    func refresh() {
        let video = videoRect
        let side = min(video.width, video.height)
        func path(in rect: CGRect) -> CGPath {
            if expanded { return CGPath(rect: rect, transform: nil) }
            switch style {
            case .window, .instant: return CGPath(rect: rect, transform: nil)
            case .neon: return CGPath(ellipseIn: rect, transform: nil)
            case .plain:
                switch shape {
                case .circle: return CGPath(ellipseIn: rect, transform: nil)
                case .rounded: return CGPath(roundedRect: rect, cornerWidth: side * 0.2, cornerHeight: side * 0.2, transform: nil)
                case .square: return CGPath(roundedRect: rect, cornerWidth: 6, cornerHeight: 6, transform: nil)
                }
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chromeLayer.frame = bounds
        chromeLayer.contentsScale = window?.backingScaleFactor ?? 2
        chromeLayer.contents = expanded ? nil : chromeImage()
        previewLayer.frame = video
        maskLayer.frame = CGRect(origin: .zero, size: video.size)
        maskLayer.path = path(in: maskLayer.frame)
        ringLayer.frame = bounds
        ringLayer.path = path(in: video.insetBy(dx: 1.5, dy: 1.5))
        ringLayer.isHidden = !showsBorder || expanded || style != .plain
        CATransaction.commit()
        window?.invalidateShadow()
    }

    // MARK: Frames

    private func chromeImage() -> NSImage? {
        guard style != .plain, bounds.width > 1, bounds.height > 1 else { return nil }
        let style = self.style
        let video = videoRect
        return NSImage(size: bounds.size, flipped: false) { rect in
            switch style {
            case .window: Self.drawWindow(in: rect, video: video)
            case .instant: Self.drawInstant(in: rect, video: video)
            case .neon: Self.drawNeon(in: rect)
            case .plain: break
            }
            return true
        }
    }

    /// A little old-school camera app window: title bar, shutter button and all.
    private static func drawWindow(in rect: NSRect, video: NSRect) {
        let body = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        body.addClip()
        NSColor(white: 0.90, alpha: 1).setFill()
        rect.fill()

        // Title bar
        let bar = NSRect(x: 0, y: rect.maxY - titleBar, width: rect.width, height: titleBar)
        NSGradient(starting: NSColor(white: 0.96, alpha: 1), ending: NSColor(white: 0.86, alpha: 1))?.draw(in: bar, angle: -90)
        let lights: [NSColor] = [NSColor(red: 1.0, green: 0.37, blue: 0.34, alpha: 1),
                                 NSColor(red: 1.0, green: 0.74, blue: 0.18, alpha: 1),
                                 NSColor(red: 0.16, green: 0.78, blue: 0.25, alpha: 1)]
        for (index, color) in lights.enumerated() {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 9 + CGFloat(index) * 16, y: bar.midY - 5.5, width: 11, height: 11)).fill()
        }

        NSColor.black.setFill()
        video.fill()

        // Toolbar: mode buttons, shutter, effects
        let tools = NSRect(x: 0, y: 0, width: rect.width, height: toolbar)
        NSGradient(starting: NSColor(white: 0.93, alpha: 1), ending: NSColor(white: 0.84, alpha: 1))?.draw(in: tools, angle: -90)
        for index in 0..<3 {
            NSColor(white: index == 1 ? 0.55 : 0.72, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 10 + CGFloat(index) * 19, y: tools.midY - 6, width: 16, height: 12),
                         xRadius: 3, yRadius: 3).fill()
        }
        let shutter = NSRect(x: rect.midX - 14, y: tools.midY - 14, width: 28, height: 28)
        NSColor(red: 0.93, green: 0.18, blue: 0.15, alpha: 1).setFill()
        NSBezierPath(ovalIn: shutter).fill()
        let symbol = NSImage.SymbolConfiguration(pointSize: 12, weight: .bold).applying(.init(paletteColors: [.white]))
        if let camera = NSImage(systemSymbolName: "camera.fill", accessibilityDescription: nil)?.withSymbolConfiguration(symbol) {
            camera.draw(in: NSRect(x: shutter.midX - camera.size.width / 2, y: shutter.midY - camera.size.height / 2,
                                   width: camera.size.width, height: camera.size.height))
        }
        if rect.width > 200 {
            let pill = NSRect(x: rect.maxX - 62, y: tools.midY - 8, width: 52, height: 16)
            NSColor(white: 0.74, alpha: 1).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
        }

        NSColor(white: 0, alpha: 0.28).setStroke()
        let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        outline.lineWidth = 1
        outline.stroke()
    }

    /// White instant-photo card with a wide bottom edge.
    private static func drawInstant(in rect: NSRect, video: NSRect) {
        NSColor(red: 0.985, green: 0.98, blue: 0.955, alpha: 1).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        NSColor(white: 0, alpha: 0.18).setStroke()
        NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).stroke()
        NSColor.black.setFill()
        video.fill()
    }

    /// Glowing pink and cyan tubes around a round video.
    private static func drawNeon(in rect: NSRect) {
        func tube(inset: CGFloat, width: CGFloat, color: NSColor, glow: CGFloat) {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = color
            shadow.shadowBlurRadius = glow
            shadow.set()
            color.setStroke()
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset))
            ring.lineWidth = width
            ring.stroke()
            ring.stroke()      // twice for a brighter glow
            NSGraphicsContext.restoreGraphicsState()
        }
        tube(inset: 9, width: 5, color: NSColor(red: 1.0, green: 0.18, blue: 0.62, alpha: 1), glow: 9)
        tube(inset: 15.5, width: 2, color: NSColor(red: 0.25, green: 0.95, blue: 1.0, alpha: 1), glow: 5)
    }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window.frame.origin
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, !expanded else { return }
        let now = NSEvent.mouseLocation
        dragged = true
        window.setFrameOrigin(NSPoint(x: dragStartOrigin.x + now.x - dragStartMouse.x,
                                      y: dragStartOrigin.y + now.y - dragStartMouse.y))
    }

    override func mouseUp(with event: NSEvent) {
        guard dragged else { return }
        settle()
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = menuProvider?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    /// After a move or resize: snap to a corner if that's switched on, otherwise just
    /// make sure the bubble is fully on a screen.
    func settle(animated: Bool = true) {
        guard let window, !expanded else { return }
        let center = NSPoint(x: window.frame.midX, y: window.frame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? window.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        var frame = window.frame
        if snapsToCorners {
            let area = visible.insetBy(dx: 24, dy: 24)
            frame.origin.x = center.x < area.midX ? area.minX : area.maxX - frame.width
            frame.origin.y = center.y < area.midY ? area.minY : area.maxY - frame.height
        } else {
            frame.origin.x = min(max(frame.origin.x, visible.minX), max(visible.minX, visible.maxX - frame.width))
            frame.origin.y = min(max(frame.origin.y, visible.minY), max(visible.minY, visible.maxY - frame.height))
        }
        if frame != window.frame { window.setFrame(frame, display: true, animate: animated) }
        onMoved?()
    }
}

/// Round grip on the camera's bottom-right corner; drag it to resize the camera.
final class ResizeHandleView: NSView {
    var onBegin: (() -> Void)?
    /// How far the pointer has travelled away from the camera, in points.
    var onDrag: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    private var start = NSPoint.zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let circle = bounds.insetBy(dx: 1, dy: 1)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(ovalIn: circle).fill()
        NSColor.white.withAlphaComponent(0.35).setStroke()
        NSBezierPath(ovalIn: circle.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let symbol = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold).applying(.init(paletteColors: [.white]))
        if let arrows = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "Resize camera")?
            .withSymbolConfiguration(symbol) {
            arrows.draw(in: NSRect(x: bounds.midX - arrows.size.width / 2, y: bounds.midY - arrows.size.height / 2,
                                   width: arrows.size.width, height: arrows.size.height))
        }
    }

    override func mouseDown(with event: NSEvent) {
        start = NSEvent.mouseLocation
        onBegin?()
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        onDrag?(((now.x - start.x) - (now.y - start.y)) / 2)     // right and down both grow it
    }

    override func mouseUp(with event: NSEvent) { onEnd?() }
}

@MainActor
final class CameraBubbleController {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "screenie.camera")
    private var activeDeviceID: String?
    private var panel: FloatingPanel?
    private var collapsedFrame: NSRect?
    private var homeOrigin: NSPoint?
    private var gear: FloatingPanel?
    private var settings: FloatingPanel?
    private var handle: FloatingPanel?
    /// Top-left corner held still while the corner handle is dragged.
    private var resizeAnchor: NSPoint?
    private var resizeStartSide: CGFloat = 0
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []

    /// Settings shown by the gear button read and write these.
    var state: AppState?

    private var side: CGFloat = 180
    private var style = BubbleStyle.plain
    private var shape = BubbleShape.circle
    private var border = true
    private var mirror = true
    private var snap = false
    private var deviceID = ""
    /// Whether the bubble should be showing. `show()` waits for camera permission, so a
    /// `hide()` that arrives in the meantime has to win.
    private var wanted = false

    /// Called if the camera can't be used so the toggle can switch back off.
    var onUnavailable: (() -> Void)?
    var menuProvider: (() -> NSMenu)?

    /// The bubble's window whether or not it's showing, once it has been shown.
    var panelID: CGWindowID? {
        guard let panel, panel.windowNumber > 0 else { return nil }
        return CGWindowID(panel.windowNumber)
    }

    var windowID: CGWindowID? {
        guard let panel, panel.isVisible else { return nil }
        return CGWindowID(panel.windowNumber)
    }

    var isExpanded: Bool { collapsedFrame != nil }

    private var view: BubbleView? { panel?.contentView as? BubbleView }

    func apply(side: CGFloat, style: BubbleStyle, shape: BubbleShape, border: Bool, mirror: Bool, snap: Bool) {
        self.side = side
        self.style = style
        self.shape = shape
        self.border = border
        self.mirror = mirror
        self.snap = snap
        guard let panel, let view else { return }

        view.style = style
        view.shape = shape
        view.showsBorder = border
        view.snapsToCorners = snap
        applyMirror(to: view)

        // Resize around the centre when the size or style changes.
        let target = BubbleView.frameSize(for: style, side: side)
        func resized(_ frame: NSRect) -> NSRect {
            if let anchor = resizeAnchor {
                return NSRect(x: anchor.x, y: anchor.y - target.height, width: target.width, height: target.height)
            }
            return NSRect(x: frame.midX - target.width / 2, y: frame.midY - target.height / 2, width: target.width, height: target.height)
        }
        if isExpanded {
            if let frame = collapsedFrame { collapsedFrame = resized(frame) }   // used when it shrinks back
        } else {
            if abs(panel.frame.width - target.width) > 0.5 || abs(panel.frame.height - target.height) > 0.5 {
                panel.setFrame(resized(panel.frame), display: true)
            }
            if resizeAnchor == nil { view.settle(animated: false) }
        }
        view.refresh()
        placeGear()
    }

    /// Switch cameras; "" means the system default.
    func setDevice(_ id: String) {
        deviceID = id
        if panel?.isVisible == true { _ = configure() }
    }

    /// Slide the bubble inside the part of the screen being recorded (Cocoa coordinates),
    /// remembering where it was so it can go back afterwards.
    func moveInto(_ area: NSRect) {
        guard let panel, panel.isVisible, !isExpanded else { return }
        let room = area.insetBy(dx: 16, dy: 16)
        var frame = panel.frame
        guard !room.contains(frame) else { return }
        frame.origin.x = min(max(frame.origin.x, room.minX), max(room.minX, room.maxX - frame.width))
        frame.origin.y = min(max(frame.origin.y, room.minY), max(room.minY, room.maxY - frame.height))
        if homeOrigin == nil { homeOrigin = panel.frame.origin }
        panel.setFrame(frame, display: true, animate: true)
    }

    /// Put the bubble back where it was before `moveInto`, unless it was dragged since.
    func returnHome() {
        guard let origin = homeOrigin else { return }
        homeOrigin = nil
        guard let panel, !isExpanded else { return }
        panel.setFrame(NSRect(origin: origin, size: panel.frame.size), display: true, animate: true)
    }

    /// Blow the camera up to fill its screen, or shrink it back.
    func toggleExpanded() {
        guard let panel, let view else { return }
        if let frame = collapsedFrame {
            collapsedFrame = nil
            view.expanded = false
            panel.hasShadow = true
            panel.setFrame(frame, display: true, animate: true)
            view.settle()
        } else {
            guard let screen = panel.screen ?? NSScreen.main else { return }
            collapsedFrame = panel.frame
            view.expanded = true
            panel.hasShadow = false
            panel.setFrame(screen.frame, display: true, animate: true)
        }
        view.refresh()
        closeSettings()
        placeGear()
    }

    func show() {
        wanted = true
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video), configure() else {
                onUnavailable?()
                return
            }
            guard wanted else { return }
            let panel = self.panel ?? makePanel()
            self.panel = panel
            if !isExpanded, homeOrigin == nil { panel.keepOnScreen() }
            panel.orderFrontRegardless()
            placeGear()
            gear?.orderFrontRegardless()
            handle?.orderFrontRegardless()
            let session = self.session
            sessionQueue.async { if !session.isRunning { session.startRunning() } }
        }
    }

    func hide() {
        wanted = false
        if isExpanded { toggleExpanded() }
        closeSettings()
        gear?.orderOut(nil)
        handle?.orderOut(nil)
        panel?.orderOut(nil)
        let session = self.session
        sessionQueue.async { if session.isRunning { session.stopRunning() } }
    }

    private func configure() -> Bool {
        let wanted = AVCaptureDevice(uniqueID: deviceID) ?? AVCaptureDevice.default(for: .video)
        guard let device = wanted else { return false }
        if device.uniqueID == activeDeviceID { return true }
        guard let input = try? AVCaptureDeviceInput(device: device) else { return activeDeviceID != nil }

        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        session.sessionPreset = .high
        let added = session.canAddInput(input)
        if added { session.addInput(input) }
        session.commitConfiguration()
        activeDeviceID = added ? device.uniqueID : nil
        if let view { applyMirror(to: view) }
        return added
    }

    private func applyMirror(to view: BubbleView) {
        guard let connection = view.previewLayer.connection, connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = mirror
    }

    private func makePanel() -> FloatingPanel {
        let frameSize = BubbleView.frameSize(for: style, side: side)
        let view = BubbleView(session: session, size: side)
        view.style = style
        view.shape = shape
        view.showsBorder = border
        view.snapsToCorners = snap
        view.menuProvider = { [weak self] in self?.menuProvider?() ?? NSMenu() }
        view.onDoubleClick = { [weak self] in self?.toggleExpanded() }
        applyMirror(to: view)

        let panel = FloatingPanel(size: frameSize)
        panel.level = .floating
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false   // the view handles dragging
        panel.contentView = view

        // Put it back where it was last time, if that spot is still on a screen.
        let defaults = UserDefaults.standard
        var origin: NSPoint?
        if defaults.object(forKey: "bubbleX") != nil {
            let saved = NSPoint(x: defaults.double(forKey: "bubbleX"), y: defaults.double(forKey: "bubbleY"))
            let center = NSPoint(x: saved.x + frameSize.width / 2, y: saved.y + frameSize.height / 2)
            if NSScreen.screens.contains(where: { $0.frame.contains(center) }) { origin = saved }
        }
        if origin == nil, let area = NSScreen.main?.visibleFrame.insetBy(dx: 24, dy: 24) {
            origin = NSPoint(x: area.minX, y: area.minY)
        }
        if let origin { panel.setFrameOrigin(origin) }

        view.onMoved = { [weak self, weak panel] in
            self?.homeOrigin = nil          // dragged by hand: this is its new home
            guard let panel else { return }
            UserDefaults.standard.set(Double(panel.frame.origin.x), forKey: "bubbleX")
            UserDefaults.standard.set(Double(panel.frame.origin.y), forKey: "bubbleY")
        }
        view.refresh()
        makeSettings(for: panel)
        return panel
    }

    // MARK: Settings button

    /// Screen-o's own controls around the camera, which recordings leave out.
    var auxiliaryWindowIDs: [CGWindowID] {
        [gear, settings, handle].compactMap { $0.map { CGWindowID($0.windowNumber) } }
    }

    private func makeSettings(for panel: FloatingPanel) {
        guard let state else { return }
        let button = FirstMouseHostingView(rootView: CameraGearButton { [weak self] in self?.toggleSettings() })
        let gear = FloatingPanel(size: NSSize(width: Self.gearSize, height: Self.gearSize))
        gear.level = .floating
        gear.isMovableByWindowBackground = false
        gear.contentView = button
        self.gear = gear

        let content = FirstMouseHostingView(rootView: CameraSettingsView(state: state) { [weak self] in self?.closeSettings() })
        let settings = FloatingPanel(size: content.fittingSize)
        settings.contentView = content
        settings.hasShadow = true
        self.settings = settings

        let grip = ResizeHandleView(frame: NSRect(x: 0, y: 0, width: Self.handleSize, height: Self.handleSize))
        grip.onBegin = { [weak self] in
            guard let self, let panel = self.panel else { return }
            self.closeSettings()
            self.resizeAnchor = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
            self.resizeStartSide = self.side
        }
        grip.onDrag = { [weak self] travel in
            guard let self, self.resizeAnchor != nil else { return }
            let wanted = Double(self.resizeStartSide + travel)
            self.state?.bubbleSide = min(max(wanted, BubbleSize.range.lowerBound), BubbleSize.range.upperBound)
        }
        grip.onEnd = { [weak self] in
            self?.resizeAnchor = nil
            self?.view?.settle()
        }
        let handle = FloatingPanel(size: grip.frame.size)
        handle.level = .floating
        handle.isMovableByWindowBackground = false
        handle.contentView = grip
        self.handle = handle

        // Keep the gear on the camera's corner however the camera moves or resizes.
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeGear() }
            })
        }
    }

    private static let gearSize: CGFloat = 28
    private static let handleSize: CGFloat = 24

    private func placeGear() {
        guard let panel, let gear else { return }
        let frame = panel.frame
        let size = Self.gearSize
        var origin: NSPoint
        if style == .neon || (style == .plain && shape == .circle) {
            origin = NSPoint(x: frame.maxX - size, y: frame.maxY - size)      // the empty corner beside a round camera
        } else {
            origin = NSPoint(x: frame.maxX + 6, y: frame.maxY - size)
            if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame, origin.x + size > visible.maxX {
                origin.x = frame.minX - size - 6
            }
        }
        gear.setFrameOrigin(origin)
        gear.alphaValue = isExpanded ? 0 : 1
        gear.ignoresMouseEvents = isExpanded

        // Resize grip: in the empty corner of a round camera, or straddling a square one's corner.
        guard let handle else { return }
        let grip = Self.handleSize
        let round = style == .neon || (style == .plain && shape == .circle)
        handle.setFrameOrigin(round ? NSPoint(x: frame.maxX - grip, y: frame.minY)
                                    : NSPoint(x: frame.maxX - grip / 2, y: frame.minY - grip / 2))
        handle.alphaValue = isExpanded ? 0 : 1
        handle.ignoresMouseEvents = isExpanded
    }

    func toggleSettings() {
        guard let settings, let gear, let host = settings.contentView else { return }
        if settings.isVisible {
            closeSettings()
            return
        }
        let size = host.fittingSize
        // Beside the camera rather than on top of it: to the right if there's room, else the left.
        let camera = (panel?.frame ?? gear.frame).union(gear.frame)
        var origin = NSPoint(x: camera.maxX + 8, y: gear.frame.maxY - size.height)
        if let visible = (gear.screen ?? NSScreen.main)?.visibleFrame {
            if origin.x + size.width > visible.maxX { origin.x = camera.minX - 8 - size.width }
            origin.x = max(origin.x, visible.minX)
            origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        }
        settings.setFrame(NSRect(origin: origin, size: size), display: true)
        settings.orderFrontRegardless()

        // A click anywhere else puts the settings away.
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            if let self, event.window !== self.settings, event.window !== self.gear { self.closeSettings() }
            return event
        }) { monitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.closeSettings() }
        }) { monitors.append(global) }
    }

    /// Displays were added, removed or rearranged.
    func screensChanged() {
        guard let panel, panel.isVisible, !isExpanded else { return }
        panel.keepOnScreen()
        placeGear()
    }

    func closeSettings() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        settings?.orderOut(nil)
    }
}
