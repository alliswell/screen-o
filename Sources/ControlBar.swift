import AppKit
import SwiftUI

// MARK: Hover hints
// System tooltips don't appear on a floating panel that never becomes the active
// window, so the bar shows its own label above whichever control the pointer is on.

private final class TrackingView: NSView {
    var onChange: ((Bool) -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onChange?(true) }
    override func mouseExited(with event: NSEvent) { onChange?(false) }
}

private struct HoverTracker: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) { view.onChange = onChange }
}

private extension View {
    func hint(_ text: String, _ current: Binding<String?>) -> some View {
        background(HoverTracker { inside in
            if inside { current.wrappedValue = text } else if current.wrappedValue == text { current.wrappedValue = nil }
        })
    }
}

// MARK: Controls

struct IconButton: View {
    let symbol: String
    var active = false
    let help: String
    @Binding var hint: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .background(active ? Color.white.opacity(0.92) : Color.clear, in: Circle())
                .foregroundStyle(active ? Color.black : Color.primary)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hint(help, $hint)
        .accessibilityLabel(help)
    }
}

struct ControlBarView: View {
    @ObservedObject var state: AppState
    @ObservedObject var annotator: Annotator
    unowned let app: AppDelegate
    @State private var hint: String?

    private let accent = Color(red: 0.93, green: 0.30, blue: 0.24)

    var body: some View {
        HStack(spacing: 8) {
            switch state.phase {
            case .recording: recordingControls
            case .saving: savingControls
            default: idleControls
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .padding(.horizontal, 22)
        .padding(.bottom, 22)
        .padding(.top, 44)                       // room for the hint label
        .overlay(alignment: .top) { hintLabel }
        .fixedSize()
        .onChange(of: state.phase) { _, _ in hint = nil }
        .onChange(of: state.paused) { _, _ in hint = nil }
        .onChange(of: annotator.drawing) { _, _ in hint = nil }
        .onChange(of: annotator.hasMarks) { _, _ in hint = nil }
    }

    @ViewBuilder private var hintLabel: some View {
        if let hint {
            Text(hint)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.8), in: Capsule())
                .fixedSize()
                .padding(.top, 8)
                .allowsHitTesting(false)
        }
    }

    private var folderHint: String {
        guard let folder = state.folder else { return "Choose the Google Drive folder to save into" }
        let name = folder.lastPathComponent
        return "Saving to \(name.count > 28 ? String(name.prefix(27)) + "…" : name) · click to switch folders"
    }

    private var recordHint: String {
        let key = " (\(HotKeys.recordLabel))"
        switch state.mode {
        case .screen: return "Record the entire screen" + key
        case .window: return "Pick a window, then record that app" + key
        case .area: return "Drag out an area, then record it" + key
        case .zoom: return "Record zoomed in, following the pointer" + key
        }
    }

    @ViewBuilder private var idleControls: some View {
        IconButton(symbol: "xmark", help: "Hide Screen-o (bring it back from the menu bar)", hint: $hint) { app.hideBar() }

        HStack(spacing: 2) {
            ForEach(CaptureMode.allCases, id: \.self) { mode in
                IconButton(symbol: mode.symbol, active: state.mode == mode, help: mode.help, hint: $hint) {
                    state.mode = mode
                }
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.08), in: Capsule())

        HStack(spacing: 0) {
            IconButton(symbol: state.cameraOn ? "video.fill" : "video.slash",
                       help: state.cameraOn ? "Camera bubble is on · click to hide" : "Camera bubble is off · click to show",
                       hint: $hint) {
                state.cameraOn.toggle()
            }
            optionsMenu("Camera options") {
                Picker("Camera", selection: $state.cameraID) {
                    Text("System Default").tag("")
                    ForEach(state.cameras) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
                Picker("Style", selection: $state.bubbleStyle) {
                    ForEach(BubbleStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Menu("Size") {
                    ForEach(BubbleSize.allCases, id: \.self) { size in
                        Button(size.label) { state.bubbleSide = Double(size.points) }
                    }
                }
                Picker("Shape", selection: $state.bubbleShape) {
                    ForEach(BubbleShape.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .disabled(state.bubbleStyle != .plain)
                Divider()
                Toggle("White Border", isOn: $state.bubbleBorder)
                Toggle("Mirror My Video", isOn: $state.bubbleMirror)
                Toggle("Snap to Screen Corners", isOn: $state.bubbleSnap)
                Divider()
                Button("Fill the Screen / Shrink Back") { app.toggleCameraFill() }
                    .disabled(!state.cameraOn)
            }
        }
        HStack(spacing: 0) {
            IconButton(symbol: state.micOn ? "mic.fill" : "mic.slash",
                       help: state.micOn ? "Microphone is on · click to mute" : "Microphone is off · click to record your voice",
                       hint: $hint) {
                state.micOn.toggle()
            }
            optionsMenu("Audio options") {
                Picker("Microphone", selection: $state.micID) {
                    Text("System Default").tag("")
                    ForEach(state.mics) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
                Toggle("Also Record Computer Audio", isOn: $state.systemAudio)
            }
        }
        Menu {
            // Folders that have gone (renamed, Drive not running) are left out.
            let folders = state.recentFolders.filter { FileManager.default.fileExists(atPath: $0.path) }
            if !folders.isEmpty {
                Section("Save Recordings To") {
                    ForEach(folders, id: \.path) { folder in
                        Button {
                            state.folder = folder
                        } label: {
                            if folder.standardizedFileURL.path == state.folder?.standardizedFileURL.path {
                                Label(state.title(for: folder), systemImage: "checkmark")
                            } else {
                                Text(state.title(for: folder))
                            }
                        }
                    }
                }
                Divider()
            }
            Button("Choose Another Folder…") { app.chooseFolder() }
            Button("Open Save Folder") { app.openFolder() }
                .disabled(state.folder == nil)
        } label: {
            Image(systemName: state.folder == nil ? "folder.badge.questionmark" : "folder")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .hint(folderHint, $hint)

        Menu {
            Picker("Countdown", selection: $state.countdown) {
                Text("Off").tag(0)
                Text("3 seconds").tag(3)
                Text("5 seconds").tag(5)
                Text("10 seconds").tag(10)
            }
            Menu("Video Quality") {
                Picker("Resolution", selection: $state.resolution) {
                    ForEach(Resolution.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                Picker("Frame Rate", selection: $state.framesPerSecond) {
                    Text("30 frames per second").tag(30)
                    Text("60 frames per second (smoother, larger files)").tag(60)
                }
                .pickerStyle(.inline)
            }
            Menu("Background Behind a Window") {
                Picker("Background", selection: $state.windowBackground) {
                    Text("None").tag(BackgroundPreset.off)
                    ForEach(BackgroundPreset.all) { Text($0.name).tag($0.hex) }
                    if state.hasCustomBackground { Text("Custom").tag(state.windowBackground) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Button("Choose a Custom Color…") { app.pickCustomBackground() }
            }
            Menu("Zoom and Follow") {
                Picker("Zoom", selection: $state.zoomLevel) {
                    ForEach(AppState.zoomLevels, id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
                }
                .pickerStyle(.inline)
                Toggle("Zoom In Closer Near Screen Edges", isOn: $state.zoomEdges)
            }
            Divider()
            Toggle("Highlight Mouse Clicks", isOn: $state.clickHighlights)
            Toggle("Hide Desktop Icons in Recordings", isOn: $state.hideDesktopIcons)
            Divider()
            Button("Choose Save Folder…") { app.chooseFolder() }
            Button("Open Save Folder") { app.openFolder() }
                .disabled(state.folder == nil)
            Toggle("Open Screen-o at Login", isOn: Binding(get: { state.launchAtLogin },
                                                            set: { app.setLaunchAtLogin($0) }))
            Divider()
            Button("Quit Screen-o") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .hint("Countdown, video quality, zoom, background and more", $hint)

        Button(action: { app.record() }) {
            HStack(spacing: 6) {
                Image(systemName: "record.circle.fill")
                Text("Record")
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(state.phase != .idle)
        .opacity(state.phase == .idle ? 1 : 0.6)
        .hint(recordHint, $hint)
    }

    /// Small arrow beside an icon that opens that icon's options.
    private func optionsMenu<Content: View>(_ help: String, @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .frame(width: 16, height: 34)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .hint(help, $hint)
        .accessibilityLabel(help)
    }

    @ViewBuilder private var recordingControls: some View {
        IconButton(symbol: state.paused ? "play.fill" : "pause.fill", active: state.paused,
                   help: (state.paused ? "Resume recording" : "Pause recording") + " (\(HotKeys.pauseLabel))",
                   hint: $hint) { app.togglePause() }
        IconButton(symbol: "arrow.counterclockwise", help: "Start this recording over", hint: $hint) { app.restart() }
        IconButton(symbol: "trash", help: "Discard this recording", hint: $hint) { app.discard() }
        annotationControls

        Button(action: { app.stopRecording() }) {
            HStack(spacing: 7) {
                Image(systemName: "stop.fill")
                Text(state.paused ? "Paused \(state.elapsedText)" : state.elapsedText).monospacedDigit()
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hint("Stop, save and copy the link (\(HotKeys.recordLabel))", $hint)
    }

    /// The pencil, plus the drawing tools while it's on. Undo and clear stay for as long as there's something drawn.
    @ViewBuilder private var annotationControls: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "pencil.tip.crop.circle", active: annotator.drawing,
                       help: (annotator.drawing ? "Stop drawing and use the mouse normally" : "Draw on the screen") + " (\(HotKeys.drawLabel))",
                       hint: $hint) { app.toggleDrawing() }
            if annotator.drawing {
                ForEach(AnnotationTool.allCases, id: \.self) { tool in
                    IconButton(symbol: tool.symbol, active: annotator.tool == tool, help: tool.help, hint: $hint) {
                        annotator.tool = tool
                    }
                }
                ForEach(Annotator.colors.indices, id: \.self) { index in
                    Button { annotator.colorIndex = index } label: {
                        Circle().fill(Color(nsColor: Annotator.colors[index].color))
                            .frame(width: 16, height: 16)
                            .padding(3)
                            .overlay(Circle().strokeBorder(annotator.colorIndex == index ? Color.primary : .clear, lineWidth: 2))
                            .frame(width: 26, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hint(Annotator.colors[index].name, $hint)
                    .accessibilityLabel(Annotator.colors[index].name)
                }
            }
            if annotator.hasMarks {
                IconButton(symbol: "arrow.uturn.backward", help: annotator.drawing ? "Undo the last mark (⌘Z)" : "Undo the last mark",
                           hint: $hint) { annotator.undo() }
                IconButton(symbol: "eraser", help: "Clear the drawing", hint: $hint) { annotator.clear() }
            }
        }
        .padding(3)
        .background(Color.primary.opacity(annotator.drawing || annotator.hasMarks ? 0.08 : 0), in: Capsule())
    }

    @ViewBuilder private var savingControls: some View {
        ProgressView().controlSize(.small)
        Text("Saving…")
            .font(.system(size: 14, weight: .medium))
            .padding(.trailing, 8)
    }
}

@MainActor
final class ControlBarController {
    private let panel: FloatingPanel
    private let host: FirstMouseHostingView<ControlBarView>
    private var placed = false

    init(state: AppState, app: AppDelegate) {
        host = FirstMouseHostingView(rootView: ControlBarView(state: state, annotator: app.annotator, app: app))
        panel = FloatingPanel(size: host.fittingSize)
        panel.contentView = host
    }

    var windowID: CGWindowID { CGWindowID(panel.windowNumber) }
    var screen: NSScreen? { panel.screen }
    var isVisible: Bool { panel.isVisible }

    func show() {
        resize()
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }

    /// Fit the panel to the current controls, keeping it centered where the user left it.
    func resize() {
        let size = host.fittingSize
        var frame = panel.frame
        if !placed, let screen = NSScreen.main {
            placed = true
            frame.origin = NSPoint(x: screen.visibleFrame.midX - size.width / 2,
                                   y: screen.visibleFrame.minY + 40)
            frame.size = size
        } else {
            let midX = frame.midX
            frame.size = size
            frame.origin.x = midX - size.width / 2
        }
        panel.setFrame(frame, display: true)
        panel.keepOnScreen()
    }
}
