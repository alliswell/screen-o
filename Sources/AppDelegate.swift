import AVFoundation
import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let state = AppState()
    private let recorder = Recorder()
    private let bubble = CameraBubbleController()
    private let countdown = Countdown()
    private let clicks = ClickHighlighter()
    let annotator = Annotator()
    private var bar: ControlBarController!
    private var result: ResultPanelController!
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var lastTarget: CaptureTarget?
    private var lastFrame: CGRect?
    private var subscriptions = Set<AnyCancellable>()

    // Elapsed time, not counting pauses.
    private var banked: TimeInterval = 0
    private var runningSince: Date?
    private var pauseBusy = false
    private var quitWhenSaved = false

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        bar = ControlBarController(state: state, app: self)
        result = ResultPanelController()
        setUpStatusItem()
        state.launchAtLogin = SMAppService.mainApp.status == .enabled
        // Click rings are drawn on screen for as long as a recording is running.
        // Not while drawing, where every stroke would set one off.
        state.$phase.combineLatest(state.$clickHighlights, annotator.$drawing).sink { [weak self] phase, wanted, drawing in
            if phase == .recording && wanted && !drawing { self?.clicks.start() } else { self?.clicks.stop() }
        }.store(in: &subscriptions)

        state.$phase.dropFirst().filter { $0 != .recording }
            .sink { [weak self] _ in self?.annotator.end() }.store(in: &subscriptions)

        // In zoom mode the view keeps still from the first stroke until drawing is turned off.
        annotator.onStroke = { [weak self] point in
            self?.recorder.holdView(at: CGPoint(x: point.x, y: NSScreen.primaryHeight - point.y))
        }
        annotator.$drawing.dropFirst().filter { !$0 }
            .sink { [weak self] _ in self?.recorder.releaseView() }.store(in: &subscriptions)

        recorder.onUnexpectedStop = { [weak self] in self?.stopRecording() }
        bubble.onUnavailable = { [weak self] in self?.state.cameraOn = false }
        bubble.menuProvider = { [weak self] in self?.bubbleMenu() ?? NSMenu() }

        state.$cameraOn.dropFirst().sink { [weak self] on in
            guard let self else { return }
            if on && self.bar.isVisible { self.bubble.show() } else if !on { self.bubble.hide() }
        }.store(in: &subscriptions)

        // Camera frame options.
        bubble.setDevice(state.cameraID)
        bubble.state = state
        bubble.apply(side: state.bubbleSide, style: state.bubbleStyle, shape: state.bubbleShape,
                     border: state.bubbleBorder, mirror: state.bubbleMirror, snap: state.bubbleSnap)
        Publishers.CombineLatest4(state.$bubbleSide, state.$bubbleShape, state.$bubbleBorder, state.$bubbleMirror)
            .combineLatest(state.$bubbleSnap, state.$bubbleStyle)
            .dropFirst()
            .sink { [weak self] frame, snap, style in
                self?.bubble.apply(side: frame.0, style: style, shape: frame.1, border: frame.2, mirror: frame.3, snap: snap)
            }.store(in: &subscriptions)
        state.$cameraID.dropFirst().sink { [weak self] id in self?.bubble.setDevice(id) }.store(in: &subscriptions)

        // The bar's width changes between idle / recording / paused / saving.
        state.$phase.dropFirst().map { _ in () }
            .merge(with: state.$paused.dropFirst().map { _ in () },
                   annotator.$drawing.dropFirst().map { _ in () },
                   annotator.$hasMarks.dropFirst().map { _ in () })
            .sink { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.bar.isVisible else { return }
                    self.bar.resize()
                }
            }.store(in: &subscriptions)

        // Cameras and microphones can be plugged in at any time.
        refreshDevices()
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refreshDevices() }
                .store(in: &subscriptions)
        }

        // Unplugging a display can leave the bar or camera somewhere that no longer exists.
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.bar.isVisible { self.bar.resize() }
                self.bubble.screensChanged()
                self.annotator.screensChanged()
            }.store(in: &subscriptions)

        // Work from any app: record/stop, pause/resume and draw.
        HotKeys.register(id: 1, keyCode: kVK_ANSI_R) { [weak self] in self?.toggleRecording() }
        HotKeys.register(id: 2, keyCode: kVK_ANSI_P) { [weak self] in self?.togglePause() }
        HotKeys.register(id: 3, keyCode: kVK_ANSI_A) { [weak self] in self?.toggleDrawing() }

        showBar()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showBar()
        return false
    }

    /// Quitting mid-recording saves what was recorded first instead of throwing it away.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard state.phase == .recording || state.phase == .saving else { return .terminateNow }
        quitWhenSaved = true
        Task {
            while pauseBusy { try? await Task.sleep(nanoseconds: 50_000_000) }   // let a pause or resume finish
            if state.phase == .recording { stopRecording() }
        }
        return .terminateLater
    }

    private func refreshDevices() {
        let cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                                       mediaType: .video, position: .unspecified).devices
        let mics = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone],
                                                    mediaType: .audio, position: .unspecified).devices
        state.cameras = cameras.map { DeviceChoice(id: $0.uniqueID, name: $0.localizedName) }
        state.mics = mics.map { DeviceChoice(id: $0.uniqueID, name: $0.localizedName) }
    }

    // MARK: Menu bar item

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "Screen-o")
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    /// Rebuilt each time it opens so it always matches what Screen-o is doing.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem.menu else { return }
        menu.removeAllItems()

        if state.phase == .recording {
            menu.addItem(ActionMenuItem("Stop and Save  \(HotKeys.recordLabel)") { [weak self] in self?.stopRecording() })
            menu.addItem(ActionMenuItem((state.paused ? "Resume" : "Pause") + "  \(HotKeys.pauseLabel)") { [weak self] in
                self?.togglePause()
            })
            menu.addItem(ActionMenuItem("Discard Recording") { [weak self] in self?.discard() })
        } else {
            menu.addItem(ActionMenuItem("Show Recorder") { [weak self] in self?.showBar() })
            menu.addItem(ActionMenuItem("Start Recording  \(HotKeys.recordLabel)") { [weak self] in self?.toggleRecording() })
        }
        menu.addItem(.separator())

        // Recordings deleted or moved in Finder or Drive drop off the list.
        let existing = state.recents.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing.count != state.recents.count { state.recents = existing }

        let recent = NSMenuItem(title: "Recent Recordings", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu()
        if state.recents.isEmpty {
            let empty = NSMenuItem(title: "Nothing recorded yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recentMenu.addItem(empty)
        }
        for item in state.recents {
            let entry = NSMenuItem(title: item.name, action: nil, keyEquivalent: "")
            let actions = NSMenu()
            if !item.link.isEmpty {
                actions.addItem(ActionMenuItem("Copy Link") { copyToClipboard(item.link) })
                actions.addItem(ActionMenuItem("Open in Browser") {
                    if let url = URL(string: item.link) { NSWorkspace.shared.open(url) }
                })
            }
            actions.addItem(ActionMenuItem("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            })
            entry.submenu = actions
            recentMenu.addItem(entry)
        }
        recent.submenu = recentMenu
        menu.addItem(recent)

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Choose Save Folder…") { [weak self] in self?.chooseFolder() })
        menu.addItem(ActionMenuItem("Open Save Folder") { [weak self] in self?.openFolder() })
        menu.addItem(ActionMenuItem("Open Screen-o at Login", checked: state.launchAtLogin) { [weak self] in
            guard let self else { return }
            self.setLaunchAtLogin(!self.state.launchAtLogin)
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Quit Screen-o") { NSApp.terminate(nil) })
    }

    private func updateStatusTitle() {
        guard let button = statusItem.button else { return }
        if state.phase == .recording {
            button.title = (state.paused ? " ⏸ " : " ") + state.elapsedText
            button.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording")
        } else {
            button.title = ""
            button.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "Screen-o")
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            alert("Couldn't change the login setting", error.localizedDescription)
        }
        state.launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Camera frame menu (right-click the bubble)

    private func bubbleMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ActionMenuItem(bubble.isExpanded ? "Shrink Back" : "Fill the Screen") { [weak self] in
            self?.bubble.toggleExpanded()
        })
        menu.addItem(.sectionHeader(title: "Style"))
        for style in BubbleStyle.allCases {
            menu.addItem(ActionMenuItem(style.label, checked: state.bubbleStyle == style) { [weak self] in
                self?.state.bubbleStyle = style
            })
        }
        menu.addItem(.sectionHeader(title: "Size"))
        for size in BubbleSize.allCases {
            menu.addItem(ActionMenuItem(size.label, checked: abs(state.bubbleSide - size.points) < 0.5) { [weak self] in
                self?.state.bubbleSide = size.points
            })
        }
        if state.bubbleStyle == .plain { menu.addItem(.sectionHeader(title: "Shape")) }
        for shape in BubbleShape.allCases where state.bubbleStyle == .plain {
            menu.addItem(ActionMenuItem(shape.label, checked: state.bubbleShape == shape) { [weak self] in
                self?.state.bubbleShape = shape
            })
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("White Border", checked: state.bubbleBorder) { [weak self] in
            self?.state.bubbleBorder.toggle()
        })
        menu.addItem(ActionMenuItem("Mirror My Video", checked: state.bubbleMirror) { [weak self] in
            self?.state.bubbleMirror.toggle()
        })
        menu.addItem(ActionMenuItem("Snap to Screen Corners", checked: state.bubbleSnap) { [weak self] in
            self?.state.bubbleSnap.toggle()
        })
        if state.cameras.count > 1 {
            menu.addItem(.sectionHeader(title: "Camera"))
            for camera in state.cameras {
                menu.addItem(ActionMenuItem(camera.name, checked: state.cameraID == camera.id) { [weak self] in
                    self?.state.cameraID = camera.id
                })
            }
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Hide Camera") { [weak self] in self?.state.cameraOn = false })
        return menu
    }

    func toggleCameraFill() { bubble.toggleExpanded() }

    // MARK: Window background colour

    func pickCustomBackground() {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.setTarget(self)
        panel.setAction(#selector(backgroundPicked(_:)))
        if let current = NSColor(hex: state.windowBackground) { panel.color = current }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func backgroundPicked(_ sender: NSColorPanel) {
        state.windowBackground = sender.color.hexString
    }

    // MARK: Bar visibility

    func showBar() {
        bar.show()
        if state.cameraOn { bubble.show() }
    }

    func hideBar() {
        guard state.phase == .idle else { return }
        bar.hide()
        bubble.hide()
    }

    // MARK: Save folder

    @discardableResult
    func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Save Recordings Here"
        panel.message = "Choose a folder inside Google Drive. Recordings are saved there and their links are copied for you."
        let cloud = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage")
        panel.directoryURL = state.folder ?? (FileManager.default.fileExists(atPath: cloud.path) ? cloud : nil)

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        state.folder = url

        if DriveLink.itemID(at: url) == nil {
            alert("That folder doesn't look like it's in Google Drive",
                  "Recordings will still be saved there, but Screen-o can only copy a link for folders synced by Google Drive for desktop.")
        }
        return true
    }

    func openFolder() {
        if let folder = state.folder { NSWorkspace.shared.open(folder) }
    }

    // MARK: Recording

    /// The record/stop shortcut.
    func toggleRecording() {
        switch state.phase {
        case .recording: stopRecording()
        case .idle:
            showBar()
            record()
        default: break
        }
    }

    func record() {
        guard state.phase == .idle else { return }
        if state.folder == nil, !chooseFolder() { return }
        result.hide()

        switch state.mode {
        case .screen:
            guard NSScreen.screens.count > 1 else {
                let screen = bar.screen ?? NSScreen.main ?? NSScreen.screens[0]
                begin(.screen(screen.displayID))
                break
            }
            // With more than one display, ask which. Passing its frame brings the camera onto it.
            state.phase = .picking
            bar.hide()
            OverlayPicker.pickScreen { [weak self] picked in
                guard let self else { return }
                self.bar.show()
                if let picked { self.begin(.screen(picked.id), frame: picked.frame) } else { self.state.phase = .idle }
            }
        case .zoom:
            let screen = bar.screen ?? NSScreen.main ?? NSScreen.screens[0]
            begin(.zoom(screen.displayID))
        case .area:
            state.phase = .picking
            bar.hide()
            OverlayPicker.pickArea { [weak self] rect in
                guard let self else { return }
                self.bar.show()
                if let rect { self.begin(.area(rect), frame: rect) } else { self.state.phase = .idle }
            }
        case .window:
            state.phase = .picking
            bar.hide()
            OverlayPicker.pickWindow { [weak self] picked in
                guard let self else { return }
                self.bar.show()
                if let picked { self.begin(.window(picked.id), frame: picked.frame) } else { self.state.phase = .idle }
            }
        }
    }

    /// `frame` is the window or area being recorded, in global Core Graphics coordinates.
    private func begin(_ target: CaptureTarget, frame: CGRect? = nil) {
        lastTarget = target
        lastFrame = frame
        state.phase = .starting

        // Bring the camera inside what's being recorded so it isn't cropped out.
        var countdownScreen: NSScreen?
        if var area = frame {
            if case .window = target, NSColor(hex: state.windowBackground) != nil {
                area = area.insetBy(dx: -Recorder.backgroundPadding, dy: -Recorder.backgroundPadding)
            }
            var cocoa = NSRect(x: area.minX, y: NSScreen.primaryHeight - area.maxY, width: area.width, height: area.height)
            let center = NSPoint(x: cocoa.midX, y: cocoa.midY)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                cocoa = cocoa.intersection(screen.frame)
            }
            bubble.moveInto(cocoa)
            countdownScreen = NSScreen.screens.first { $0.frame.contains(center) }
        }

        Task {
            guard await countdown.run(seconds: state.countdown, on: countdownScreen ?? bar.screen) else {
                state.phase = .idle
                bubble.returnHome()
                return
            }
            var options = CaptureOptions()
            options.microphone = state.micOn
            if options.microphone { options.microphone = await AVCaptureDevice.requestAccess(for: .audio) }
            options.microphoneID = state.micID.isEmpty ? nil : state.micID
            options.systemAudio = state.systemAudio
            options.maxHeight = state.resolution.maxHeight
            options.framesPerSecond = state.framesPerSecond
            options.hideDesktopIcons = state.hideDesktopIcons
            options.excluded = Set([bar.windowID, result.windowID] + bubble.auxiliaryWindowIDs)
            if case .zoom = target {
                options.pinned = bubble.panelID
                options.zoom = state.zoomLevel
                options.zoomEdges = state.zoomEdges
            }
            if case .window = target { options.background = NSColor(hex: state.windowBackground)?.cgColor }

            do {
                try await recorder.start(target: target, options: options)
                banked = 0
                runningSince = Date()
                state.elapsed = 0
                state.paused = false
                state.phase = .recording
                updateStatusTitle()
                timer?.invalidate()
                timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.tick() }
                }
            } catch {
                state.phase = .idle
                bubble.returnHome()
                captureFailed(error)
            }
        }
    }

    private func tick() {
        guard state.phase == .recording else { return }
        state.elapsed = banked + (runningSince.map { Date().timeIntervalSince($0) } ?? 0)
        updateStatusTitle()
    }

    /// The pause button and the pause shortcut.
    func togglePause() {
        guard state.phase == .recording, !pauseBusy else { return }
        pauseBusy = true
        Task {
            defer { pauseBusy = false }
            if state.paused {
                do {
                    try await recorder.resume()
                    runningSince = Date()
                    state.paused = false
                } catch {
                    alert("Couldn't resume", error.localizedDescription + " You can still stop to save what was recorded.")
                }
            } else {
                if let since = runningSince { banked += Date().timeIntervalSince(since) }
                runningSince = nil
                await recorder.pause()
                state.paused = true
            }
            tick()
        }
    }

    /// The pencil button and the drawing shortcut.
    func toggleDrawing() {
        guard state.phase == .recording else { return }
        annotator.toggle()
        if annotator.drawing && !bar.isVisible { showBar() }   // the tools are on it
    }

    private func endTiming() {
        timer?.invalidate()
        timer = nil
        runningSince = nil
        state.paused = false
    }

    func stopRecording() {
        guard state.phase == .recording, !pauseBusy else { return }
        state.phase = .saving
        endTiming()
        updateStatusTitle()
        Task {
            do {
                let temp = try await recorder.stop()
                bubble.returnHome()
                let name = Self.fileName()
                let chosen = state.folder
                // If the save folder has gone (renamed, Drive not running), keep the recording
                // in Movies rather than losing it.
                let (destination, fellBack) = try await Task.detached(priority: .userInitiated) { () -> (URL, Bool) in
                    if let chosen {
                        let wanted = chosen.appendingPathComponent(name)
                        if (try? FileManager.default.moveItem(at: temp, to: wanted)) != nil { return (wanted, false) }
                    }
                    let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
                        ?? FileManager.default.homeDirectoryForCurrentUser
                    try FileManager.default.createDirectory(at: movies, withIntermediateDirectories: true)
                    let spare = movies.appendingPathComponent(name)
                    try FileManager.default.moveItem(at: temp, to: spare)
                    return (spare, true)
                }.value
                state.phase = .idle
                // Listed straight away, so it's there even if Screen-o quits before Drive answers.
                state.recents = Array(([Recent(name: name, path: destination.path, link: "")] + state.recents).prefix(10))
                if quitWhenSaved {
                    NSApp.reply(toApplicationShouldTerminate: true)
                    return
                }
                result.show(file: destination)
                if fellBack {
                    result.model.status = .noLink
                    alert("Saved to your Movies folder instead",
                          "Screen-o couldn't save into \(chosen?.lastPathComponent ?? "the save folder"), so the recording is in Movies. Choose a save folder again from the menu bar.")
                    return
                }

                let id = await DriveLink.waitForID(at: destination, timeout: 120)
                let link = id.map(DriveLink.link(forID:)) ?? ""
                if !link.isEmpty, let index = state.recents.firstIndex(where: { $0.path == destination.path }) {
                    state.recents[index].link = link
                }
                // A newer recording may have taken over the card while Drive was working.
                guard result.model.file == destination else { return }
                if link.isEmpty {
                    result.model.status = .noLink
                } else {
                    copyToClipboard(link)
                    result.model.status = .ready(link)
                    NSSound(named: "Glass")?.play()
                }
            } catch {
                state.phase = .idle
                bubble.returnHome()
                if quitWhenSaved {
                    NSApp.reply(toApplicationShouldTerminate: true)
                    return
                }
                alert("Couldn't save the recording", error.localizedDescription)
            }
        }
    }

    func discard(then next: (() -> Void)? = nil) {
        guard state.phase == .recording, !pauseBusy else { return }
        state.phase = .saving
        endTiming()
        updateStatusTitle()
        Task {
            await recorder.cancel()
            state.phase = .idle
            if quitWhenSaved {
                NSApp.reply(toApplicationShouldTerminate: true)
                return
            }
            if next == nil { bubble.returnHome() }
            next?()
        }
    }

    func restart() {
        guard let target = lastTarget else { return }
        let frame = lastFrame
        discard { [weak self] in self?.begin(target, frame: frame) }
    }

    private static func fileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Screen-o \(formatter.string(from: Date())).mp4"
    }

    // MARK: Alerts

    private func captureFailed(_ error: Error) {
        guard !CGPreflightScreenCaptureAccess() else {
            alert("Couldn't start recording", error.localizedDescription)
            return
        }
        let box = NSAlert()
        box.messageText = "Screen-o needs permission to record your screen"
        box.informativeText = "Turn on Screen-o under Privacy & Security → Screen & System Audio Recording, then quit and reopen Screen-o."
        box.addButton(withTitle: "Open System Settings")
        box.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if box.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func alert(_ title: String, _ detail: String) {
        let box = NSAlert()
        box.messageText = title
        box.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        box.runModal()
    }
}
