import AppKit
import SwiftUI

enum CaptureMode: String, CaseIterable {
    case screen, window, area, zoom

    var symbol: String {
        switch self {
        case .screen: return "desktopcomputer"
        case .window: return "macwindow"
        case .area: return "rectangle.dashed"
        case .zoom: return "plus.magnifyingglass"
        }
    }

    var help: String {
        switch self {
        case .screen: return "Record the entire screen"
        case .window: return "Record one app's window"
        case .area: return "Record a selected area"
        case .zoom: return "Zoom in and follow the pointer"
        }
    }
}

enum Phase: Equatable {
    case idle, picking, starting, recording, saving
}

enum Resolution: String, CaseIterable {
    case native, p1080, p720

    var maxHeight: Int? {
        switch self {
        case .native: return nil
        case .p1080: return 1080
        case .p720: return 720
        }
    }

    var label: String {
        switch self {
        case .native: return "Full Resolution (sharpest, largest files)"
        case .p1080: return "1080p"
        case .p720: return "720p (smallest files)"
        }
    }
}

struct Recent: Codable, Identifiable {
    var name: String
    var path: String
    var link: String
    var id: String { path }
}

struct DeviceChoice: Hashable, Identifiable {
    var id: String       // AVCaptureDevice.uniqueID
    var name: String
}

struct BackgroundPreset: Identifiable {
    let name: String
    let hex: String
    var id: String { hex }

    static let off = "off"
    static let all = [
        BackgroundPreset(name: "Black", hex: "000000"),
        BackgroundPreset(name: "Charcoal", hex: "1F2125"),
        BackgroundPreset(name: "White", hex: "FFFFFF"),
        BackgroundPreset(name: "Light Gray", hex: "E9EAEE"),
        BackgroundPreset(name: "Blue", hex: "2F6BFF"),
        BackgroundPreset(name: "Teal", hex: "12857A"),
        BackgroundPreset(name: "Coral", hex: "E8472F"),
        BackgroundPreset(name: "Purple", hex: "6B4EE6"),
    ]
}

@MainActor
final class AppState: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var mode: CaptureMode { didSet { defaults.set(mode.rawValue, forKey: "mode") } }
    @Published var cameraOn: Bool { didSet { defaults.set(cameraOn, forKey: "cameraOn") } }
    @Published var micOn: Bool { didSet { defaults.set(micOn, forKey: "micOn") } }
    @Published var systemAudio: Bool { didSet { defaults.set(systemAudio, forKey: "systemAudio") } }
    @Published var folder: URL? {
        didSet {
            defaults.set(folder?.path, forKey: "folderPath")
            if let folder { remember(folder) }
        }
    }
    /// Save folders used lately, newest first, for hopping between projects.
    @Published var recentFolders: [URL] = [] {
        didSet { defaults.set(recentFolders.map(\.path), forKey: "recentFolders") }
    }

    private func remember(_ folder: URL) {
        let path = folder.standardizedFileURL.path
        guard recentFolders.first?.standardizedFileURL.path != path else { return }
        recentFolders = Array(([folder] + recentFolders.filter { $0.standardizedFileURL.path != path }).prefix(8))
    }

    /// Menu title for a save folder: its name, plus its parent when two share a name.
    func title(for folder: URL) -> String {
        let name = folder.lastPathComponent
        let twins = recentFolders.filter { $0.lastPathComponent == name }.count
        return twins > 1 ? "\(folder.deletingLastPathComponent().lastPathComponent) / \(name)" : name
    }

    // Camera frame
    /// Height of the camera video in points; the slider by the camera sets it.
    @Published var bubbleSide: Double { didSet { defaults.set(bubbleSide, forKey: "bubbleSide") } }
    @Published var bubbleStyle: BubbleStyle { didSet { defaults.set(bubbleStyle.rawValue, forKey: "bubbleStyle") } }
    @Published var bubbleShape: BubbleShape { didSet { defaults.set(bubbleShape.rawValue, forKey: "bubbleShape") } }
    @Published var bubbleBorder: Bool { didSet { defaults.set(bubbleBorder, forKey: "bubbleBorder") } }
    @Published var bubbleMirror: Bool { didSet { defaults.set(bubbleMirror, forKey: "bubbleMirror") } }
    @Published var bubbleSnap: Bool { didSet { defaults.set(bubbleSnap, forKey: "bubbleSnap") } }

    // Devices ("" = system default)
    @Published var cameraID: String { didSet { defaults.set(cameraID, forKey: "cameraID") } }
    @Published var micID: String { didSet { defaults.set(micID, forKey: "micID") } }
    @Published var cameras: [DeviceChoice] = []
    @Published var mics: [DeviceChoice] = []

    // Recording options
    /// Seconds to count down before recording starts; 0 turns it off.
    @Published var countdown: Int { didSet { defaults.set(countdown, forKey: "countdown") } }
    @Published var resolution: Resolution { didSet { defaults.set(resolution.rawValue, forKey: "resolution") } }
    @Published var framesPerSecond: Int { didSet { defaults.set(framesPerSecond, forKey: "fps") } }
    @Published var clickHighlights: Bool { didSet { defaults.set(clickHighlights, forKey: "clickHighlights") } }
    @Published var hideDesktopIcons: Bool { didSet { defaults.set(hideDesktopIcons, forKey: "hideDesktopIcons") } }
    /// Zoom mode: how far in (1.5 = 150%).
    @Published var zoomLevel: Double { didSet { defaults.set(zoomLevel, forKey: "zoomLevel") } }
    /// Zoom mode: zoom in further near the screen's edges so the pointer stays centred.
    @Published var zoomEdges: Bool { didSet { defaults.set(zoomEdges, forKey: "zoomEdges") } }
    static let zoomLevels: [Double] = [1.25, 1.5, 2, 2.5, 3, 4]
    /// "off", or a hex colour drawn behind the app in window mode.
    @Published var windowBackground: String { didSet { defaults.set(windowBackground, forKey: "windowBackground") } }

    @Published var recents: [Recent] = [] {
        didSet { defaults.set(try? JSONEncoder().encode(recents), forKey: "recents") }
    }
    @Published var launchAtLogin = false

    @Published var phase: Phase = .idle
    @Published var paused = false
    @Published var elapsed: TimeInterval = 0

    init() {
        defaults.register(defaults: [
            "cameraOn": true, "micOn": true, "systemAudio": false,
            "bubbleBorder": true, "bubbleMirror": true, "bubbleSnap": false,
            "countdown": 3, "fps": 30, "clickHighlights": true, "hideDesktopIcons": true,
            "windowBackground": BackgroundPreset.off, "zoomLevel": 1.5, "zoomEdges": false,
        ])
        mode = CaptureMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .screen
        cameraOn = defaults.bool(forKey: "cameraOn")
        micOn = defaults.bool(forKey: "micOn")
        systemAudio = defaults.bool(forKey: "systemAudio")
        if defaults.object(forKey: "bubbleSide") != nil {
            bubbleSide = min(max(defaults.double(forKey: "bubbleSide"), BubbleSize.range.lowerBound), BubbleSize.range.upperBound)
        } else {
            // Older versions stored one of four named sizes.
            bubbleSide = Double((BubbleSize(rawValue: defaults.string(forKey: "bubbleSize") ?? "") ?? .medium).points)
        }
        bubbleStyle = BubbleStyle(rawValue: defaults.string(forKey: "bubbleStyle") ?? "") ?? .plain
        bubbleShape = BubbleShape(rawValue: defaults.string(forKey: "bubbleShape") ?? "") ?? .circle
        bubbleBorder = defaults.bool(forKey: "bubbleBorder")
        bubbleMirror = defaults.bool(forKey: "bubbleMirror")
        bubbleSnap = defaults.bool(forKey: "bubbleSnap")
        cameraID = defaults.string(forKey: "cameraID") ?? ""
        micID = defaults.string(forKey: "micID") ?? ""
        countdown = defaults.integer(forKey: "countdown")
        resolution = Resolution(rawValue: defaults.string(forKey: "resolution") ?? "") ?? .native
        framesPerSecond = defaults.integer(forKey: "fps") == 60 ? 60 : 30
        clickHighlights = defaults.bool(forKey: "clickHighlights")
        hideDesktopIcons = defaults.bool(forKey: "hideDesktopIcons")
        let savedZoom = defaults.double(forKey: "zoomLevel")
        zoomLevel = Self.zoomLevels.contains(savedZoom) ? savedZoom : 1.5
        zoomEdges = defaults.bool(forKey: "zoomEdges")
        windowBackground = defaults.string(forKey: "windowBackground") ?? BackgroundPreset.off
        if let data = defaults.data(forKey: "recents"),
           let saved = try? JSONDecoder().decode([Recent].self, from: data) {
            recents = saved
        }
        if let path = defaults.string(forKey: "folderPath") {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                folder = URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        recentFolders = (defaults.stringArray(forKey: "recentFolders") ?? []).map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let folder { remember(folder) }
    }

    var elapsedText: String {
        let t = Int(elapsed)
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    /// True when the chosen background isn't one of the presets.
    var hasCustomBackground: Bool {
        windowBackground != BackgroundPreset.off && !BackgroundPreset.all.contains { $0.hex == windowBackground }
    }
}

extension NSColor {
    convenience init?(hex: String) {
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                  green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "000000" }
        return String(format: "%02X%02X%02X",
                      Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()))
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    /// Height of the primary display, used to flip between Cocoa (bottom-left) and
    /// Core Graphics (top-left) global coordinates.
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
}

/// Borderless floating panel used for the control bar, camera bubble and result card.
final class FloatingPanel: NSPanel {
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }

    /// True when the whole panel is inside one screen's usable area.
    var isFullyOnScreen: Bool {
        NSScreen.screens.contains { $0.visibleFrame.contains(frame) }
    }

    /// Slide the panel back inside the nearest screen if any part of it is out of view,
    /// e.g. after a display was unplugged or it was dragged past an edge.
    func keepOnScreen() {
        guard !isFullyOnScreen else { return }
        let overlap: (NSScreen) -> CGFloat = { screen in
            let shared = screen.frame.intersection(self.frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        let nearest = NSScreen.screens.max { overlap($0) < overlap($1) }
        guard let screen = (nearest.map(overlap) ?? 0) > 0 ? nearest : (NSScreen.main ?? NSScreen.screens.first) else { return }
        let area = screen.visibleFrame
        var origin = frame.origin
        origin.x = min(max(origin.x, area.minX), max(area.minX, area.maxX - frame.width))
        origin.y = min(max(origin.y, area.minY), max(area.minY, area.maxY - frame.height))
        setFrameOrigin(origin)
    }
}

/// Hosting view whose buttons respond to the first click even when the panel isn't key.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Menu item that runs a closure, for menus built in code.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, checked: Bool = false, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() { handler() }
}
