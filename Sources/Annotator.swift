import AppKit
import Carbon.HIToolbox
import SwiftUI

enum AnnotationTool: String, CaseIterable {
    case pen, arrow, box

    var symbol: String {
        switch self {
        case .pen: return "scribble"
        case .arrow: return "arrow.up.right"
        case .box: return "rectangle"
        }
    }

    var help: String {
        switch self {
        case .pen: return "Draw freehand"
        case .arrow: return "Draw an arrow"
        case .box: return "Draw a box"
        }
    }
}

struct AnnotationMark {
    let tool: AnnotationTool
    let color: NSColor
    var points: [NSPoint]

    /// Too small to be anything but a stray click.
    var isStray: Bool {
        guard let first = points.first else { return true }
        return !points.contains { hypot($0.x - first.x, $0.y - first.y) > 4 }
    }

    func draw() {
        guard let first = points.first, let last = points.last else { return }
        color.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        switch tool {
        case .pen:
            // Curve through the midpoints so quick strokes don't look angular.
            path.move(to: first)
            for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
                path.curve(to: NSPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), controlPoint: point)
            }
            path.line(to: last)
        case .arrow:
            let length = hypot(last.x - first.x, last.y - first.y)
            let angle = atan2(last.y - first.y, last.x - first.x)
            let head = min(26, length * 0.5)
            path.move(to: first)
            path.line(to: last)
            for side in [-1.0, 1.0] {
                let turn = angle + .pi + side * .pi / 6
                path.move(to: last)
                path.line(to: NSPoint(x: last.x + cos(turn) * head, y: last.y + sin(turn) * head))
            }
        case .box:
            path.appendRoundedRect(NSRect(x: min(first.x, last.x), y: min(first.y, last.y),
                                          width: abs(last.x - first.x), height: abs(last.y - first.y)),
                                   xRadius: 4, yRadius: 4)
        }
        path.stroke()
    }
}

/// One display's worth of drawing.
final class AnnotationView: NSView {
    weak var annotator: Annotator?
    private(set) var marks: [AnnotationMark] = []
    private var current: AnnotationMark?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let annotator else { return }
        if let window { annotator.onStroke?(window.convertPoint(toScreen: event.locationInWindow)) }
        current = AnnotationMark(tool: annotator.tool, color: annotator.color,
                                 points: [convert(event.locationInWindow, from: nil)])
    }

    override func mouseDragged(with event: NSEvent) {
        guard var mark = current else { return }
        let point = convert(event.locationInWindow, from: nil)
        if mark.tool == .pen { mark.points.append(point) } else { mark.points = [mark.points[0], point] }
        current = mark
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) { finishStroke() }

    func finishStroke() {
        guard let mark = current else { return }
        current = nil
        needsDisplay = true
        if !mark.isStray { add(mark) }
    }

    func add(_ mark: AnnotationMark) {
        marks.append(mark)
        needsDisplay = true
        annotator?.added(in: self)
    }

    func removeLast() {
        _ = marks.popLast()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        marks.forEach { $0.draw() }
        current?.draw()
    }
}

/// Draws on top of everything while recording. The drawing lives in see-through windows over each
/// display, so it's recorded like anything else on screen. Turning drawing off leaves the marks up
/// and lets clicks through to the apps underneath.
@MainActor
final class Annotator: ObservableObject {
    static let colors: [(name: String, color: NSColor)] = [
        ("Red", .systemRed), ("Yellow", .systemYellow), ("Green", .systemGreen), ("Blue", .systemBlue),
    ]

    @Published private(set) var drawing = false
    @Published private(set) var hasMarks = false
    @Published var tool = AnnotationTool.pen
    @Published var colorIndex = 0

    var color: NSColor { Self.colors[colorIndex].color }

    /// Called as each stroke begins, with where it starts in Cocoa screen coordinates.
    var onStroke: ((NSPoint) -> Void)?

    private var panels: [NSPanel] = []
    private var history: [AnnotationView] = []   // which display each mark went on, for undo

    func toggle() { drawing ? stop() : start() }

    func start() {
        guard !drawing else { return }
        if panels.isEmpty { makePanels() }
        for panel in panels {
            // Setting this explicitly also makes the see-through parts catch the mouse.
            panel.ignoresMouseEvents = false
            panel.orderFrontRegardless()
        }
        drawing = true
        // System-wide only while drawing, because the app being recorded keeps the keyboard.
        HotKeys.register(id: 10, keyCode: kVK_Escape, modifiers: 0) { [weak self] in self?.stop() }
        HotKeys.register(id: 11, keyCode: kVK_ANSI_Z, modifiers: cmdKey) { [weak self] in self?.undo() }
    }

    func stop() {
        guard drawing else { return }
        views.forEach { $0.finishStroke() }
        drawing = false
        HotKeys.unregister(id: 10)
        HotKeys.unregister(id: 11)
        panels.forEach { $0.ignoresMouseEvents = true }
        if !hasMarks { removePanels() }
    }

    func undo() {
        guard let view = history.popLast() else { return }
        view.removeLast()
        hasMarks = !history.isEmpty
        if !hasMarks && !drawing { removePanels() }
    }

    func clear() {
        while !history.isEmpty { undo() }
    }

    /// The recording is over.
    func end() {
        stop()
        clear()
    }

    /// Marks can't be placed sensibly once the displays have been rearranged.
    func screensChanged() {
        guard !panels.isEmpty, Set(panels.map { NSStringFromRect($0.frame) }) != Set(NSScreen.screens.map { NSStringFromRect($0.frame) })
        else { return }
        end()
    }

    func added(in view: AnnotationView) {
        history.append(view)
        hasMarks = true
    }

    var views: [AnnotationView] { panels.compactMap { $0.contentView as? AnnotationView } }

    private func makePanels() {
        panels = NSScreen.screens.map { screen in
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            // Just under the bar and camera bubble, so both can still be used while drawing.
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let view = AnnotationView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.annotator = self
            panel.contentView = view
            panel.setFrame(screen.frame, display: false)
            return panel
        }
    }

    private func removePanels() {
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }
}
