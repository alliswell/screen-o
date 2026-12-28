import AVFoundation
import AppKit
import ScreenCaptureKit

enum CaptureTarget {
    case screen(CGDirectDisplayID)
    case area(CGRect)        // global Core Graphics coordinates (top-left origin)
    case window(CGWindowID)
    case zoom(CGDirectDisplayID)   // the screen, zoomed in on a view that follows the pointer
}

struct CaptureOptions {
    var microphone = true
    var microphoneID: String?            // nil = system default
    var systemAudio = false
    var maxHeight: Int?                  // nil = full resolution
    var framesPerSecond = 30
    var hideDesktopIcons = false
    var background: CGColor?             // window mode: solid colour behind the app
    var zoom: CGFloat = 1.5              // zoom mode: how far in
    var zoomEdges = false                // zoom mode: go in closer near the display's edges
    var pinned: CGWindowID?              // zoom mode: a window kept in place in the view (the camera)
    var excluded: Set<CGWindowID> = []   // our own controls
}

enum RecorderError: LocalizedError {
    case noDisplay, windowGone, notRecording, noOutput, stitchFailed

    var errorDescription: String? {
        switch self {
        case .noDisplay: return "No display is available to record."
        case .windowGone: return "That window is no longer available."
        case .notRecording: return "Nothing is being recorded."
        case .noOutput: return "The recording came out empty."
        case .stitchFailed: return "The paused sections couldn't be joined into one video."
        }
    }
}

/// Records with ScreenCaptureKit. Pausing ends the current file and resuming starts
/// another; `stop()` joins the pieces into a single video.
@MainActor
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var zoomWriter: ZoomWriter?
    // Zoom mode: the held view, or where to hold it, carried across a pause.
    private var heldView: CGRect?
    private var heldPoint: CGPoint?
    private var sideStreams: [SCStream] = []   // zoom mode: the other displays and the camera
    private var finished = false
    private var segments: [URL] = []
    private var target: CaptureTarget?
    private var options = CaptureOptions()
    private var outputSize: (width: Int, height: Int)?   // fixed after the first segment so pieces match
    /// SCStreamConfiguration.backgroundColor is an `assign` property: it doesn't keep the colour
    /// alive, so a temporary one is freed before capture reads it and the app crashes. Hold it here.
    private var backgroundColor: CGColor?

    /// Padding, in points, around a window recorded on a solid background.
    static let backgroundPadding: CGFloat = 56

    /// Called when the stream ends on its own (e.g. "Stop Sharing" in the menu bar).
    var onUnexpectedStop: (() -> Void)?

    func start(target: CaptureTarget, options: CaptureOptions) async throws {
        self.target = target
        self.options = options
        segments = []
        outputSize = nil
        releaseView()
        do {
            try await startSegment()
        } catch {
            self.target = nil
            throw error
        }
    }

    /// Zoom mode: stop following the pointer, with `point` (global, top-left origin) in view.
    func holdView(at point: CGPoint) {
        if let zoomWriter {
            zoomWriter.hold(at: point)
        } else if heldView?.contains(point) != true, heldPoint == nil {   // drawing while paused
            heldView = nil
            heldPoint = point
        }
    }

    /// Zoom mode: follow the pointer again.
    func releaseView() {
        heldView = nil
        heldPoint = nil
        zoomWriter?.release()
    }

    func pause() async { await finishSegment() }

    func resume() async throws {
        guard target != nil else { throw RecorderError.notRecording }
        try await startSegment()
    }

    /// Stops capture and returns the finished temporary file.
    func stop() async throws -> URL {
        guard target != nil else { throw RecorderError.notRecording }
        await finishSegment()
        target = nil
        let pieces = segments.filter { Self.fileSize($0) > 0 }
        segments = []
        guard let first = pieces.first else { throw RecorderError.noOutput }
        return pieces.count == 1 ? first : try await stitch(pieces)
    }

    /// Stops capture and throws the footage away.
    func cancel() async {
        await finishSegment()
        target = nil
        segments.forEach { try? FileManager.default.removeItem(at: $0) }
        segments = []
    }

    // MARK: Segments

    private func startSegment() async throws {
        guard let target else { throw RecorderError.notRecording }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let fallback = content.displays.first else { throw RecorderError.noDisplay }

        func findDisplay(containing rect: CGRect) -> SCDisplay {
            let mid = CGPoint(x: rect.midX, y: rect.midY)
            return content.displays.first { $0.frame.contains(mid) } ?? fallback
        }
        func local(_ rect: CGRect, in display: SCDisplay) -> CGRect {
            rect.intersection(display.frame)
                .offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
                .integral
        }

        var hidden = content.windows.filter { options.excluded.contains($0.windowID) }
        if options.hideDesktopIcons {
            // Finder draws desktop icons in windows that sit below the normal window layer.
            hidden += content.windows.filter {
                $0.owningApplication?.bundleIdentifier == "com.apple.finder" && $0.windowLayer < 0
            }
        }

        // In zoom mode the camera is left out of the screen picture and drawn back on top of the moving view.
        var pinnedWindow: SCWindow?
        if case .zoom = target, let id = options.pinned {
            pinnedWindow = content.windows.first { $0.windowID == id }
            if let pinnedWindow { hidden.append(pinnedWindow) }
        }

        let config = SCStreamConfiguration()
        let display: SCDisplay
        let filter: SCContentFilter
        var sourceRect: CGRect?
        var zoom: CGFloat?

        switch target {
        case .screen(let id):
            display = content.displays.first { $0.displayID == id } ?? fallback
            filter = SCContentFilter(display: display, excludingWindows: hidden)
        case .area(let rect):
            display = findDisplay(containing: rect)
            filter = SCContentFilter(display: display, excludingWindows: hidden)
            sourceRect = local(rect, in: display)
        case .window(let id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else {
                throw RecorderError.windowGone
            }
            display = findDisplay(containing: window.frame)
            let ownPID = ProcessInfo.processInfo.processIdentifier
            if let owner = window.owningApplication {
                // The whole app (so its menus and sheets show) plus Screen-o's camera bubble.
                let me = content.applications.filter { $0.processID == ownPID }
                filter = SCContentFilter(display: display, including: [owner] + me, exceptingWindows: hidden)
            } else {
                let mine = content.windows.filter {
                    $0.owningApplication?.processID == ownPID && !options.excluded.contains($0.windowID)
                }
                filter = SCContentFilter(display: display, including: [window] + mine)
            }
            let padding = options.background == nil ? 0 : Self.backgroundPadding
            sourceRect = local(window.frame.insetBy(dx: -padding, dy: -padding), in: display)
            let background = options.background ?? CGColor(gray: 0, alpha: 1)
            backgroundColor = background
            config.backgroundColor = background
        case .zoom(let id):
            display = content.displays.first { $0.displayID == id } ?? fallback
            filter = SCContentFilter(display: display, excludingWindows: hidden)
            zoom = max(1, options.zoom)
        }

        if outputSize == nil {
            let scale = CGFloat(filter.pointPixelScale)
            let points = sourceRect?.size ?? display.frame.size
            var width = points.width * scale / (zoom ?? 1)
            var height = points.height * scale / (zoom ?? 1)
            if let maxHeight = options.maxHeight, height > CGFloat(maxHeight) {
                width *= CGFloat(maxHeight) / height
                height = CGFloat(maxHeight)
            }
            outputSize = (Self.even(width), Self.even(height))
        }

        let size = outputSize ?? (1920, 1080)
        // Zoom mode captures the whole display with enough pixels that the cropped view stays sharp.
        if let zoom {
            // Going in closer at the edges needs more pixels than the usual view, up to all the display has.
            let scale = CGFloat(filter.pointPixelScale)
            let reach = options.zoomEdges ? max(zoom, ZoomWriter.closest) : zoom
            config.width = Self.even(min(CGFloat(size.width) * reach, display.frame.width * scale))
            config.height = Self.even(min(CGFloat(size.height) * reach, display.frame.height * scale))
        } else {
            config.width = size.width
            config.height = size.height
        }
        config.scalesToFit = true
        if let sourceRect { config.sourceRect = sourceRect }
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, options.framesPerSecond)))
        config.showsCursor = true
        config.queueDepth = 6
        config.capturesAudio = options.systemAudio
        config.excludesCurrentProcessAudio = true
        config.captureMicrophone = options.microphone
        if options.microphone, let id = options.microphoneID { config.microphoneCaptureDeviceID = id }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Screen-o", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(UUID().uuidString + ".mp4")

        if zoom != nil {
            config.sampleRate = 48_000
            config.channelCount = 2
        }
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        if let zoom {
            let writer = try ZoomWriter(url: url, displayFrame: display.frame, output: size, zoom: zoom, closerAtEdges: options.zoomEdges,
                                        framesPerSecond: options.framesPerSecond,
                                        systemAudio: options.systemAudio, microphone: options.microphone)
            let feed = DisplayFeed(frame: display.frame)
            writer.displays = [feed]
            try stream.addStreamOutput(feed, type: .screen, sampleHandlerQueue: writer.queue)
            // The other displays, so the view can follow the pointer onto them.
            let perPoint = CGFloat(config.width) / display.frame.width
            for other in content.displays where other.displayID != display.displayID {
                let otherFilter = SCContentFilter(display: other, excludingWindows: hidden)
                let density = min(perPoint, CGFloat(otherFilter.pointPixelScale))
                let look = SCStreamConfiguration()
                look.width = Self.even(other.frame.width * density)
                look.height = Self.even(other.frame.height * density)
                look.minimumFrameInterval = config.minimumFrameInterval
                look.showsCursor = true
                look.queueDepth = 6
                let otherFeed = DisplayFeed(frame: other.frame)
                let side = SCStream(filter: otherFilter, configuration: look, delegate: nil)
                do {
                    try side.addStreamOutput(otherFeed, type: .screen, sampleHandlerQueue: writer.queue)
                    try await side.startCapture()
                    writer.displays.append(otherFeed)
                    sideStreams.append(side)
                } catch {
                    NSLog("Screen-o: couldn't capture another display: \(error.localizedDescription)")
                }
            }
            if options.systemAudio { try stream.addStreamOutput(writer, type: .audio, sampleHandlerQueue: writer.queue) }
            if options.microphone { try stream.addStreamOutput(writer, type: .microphone, sampleHandlerQueue: writer.queue) }
            if let pinnedWindow {
                let feed = PinnedWindow(windowID: pinnedWindow.windowID)
                let scale = CGFloat(filter.pointPixelScale)
                let look = SCStreamConfiguration()
                look.width = Self.even(pinnedWindow.frame.width * scale)
                look.height = Self.even(pinnedWindow.frame.height * scale)
                look.pixelFormat = kCVPixelFormatType_32BGRA   // keeps the see-through corners
                look.showsCursor = false
                look.ignoreShadowsSingleWindow = true
                look.backgroundColor = .clear
                look.minimumFrameInterval = config.minimumFrameInterval
                let camera = SCStream(filter: SCContentFilter(desktopIndependentWindow: pinnedWindow), configuration: look, delegate: nil)
                do {
                    try camera.addStreamOutput(feed, type: .screen, sampleHandlerQueue: writer.queue)
                    try await camera.startCapture()
                    writer.pinned = feed
                    sideStreams.append(camera)
                } catch {
                    NSLog("Screen-o: couldn't pin the camera: \(error.localizedDescription)")
                }
            }
            do {
                try await stream.startCapture()
                try writer.begin()
            } catch {
                try? await stream.stopCapture()
                await stopSideStreams()
                throw error
            }
            if let heldPoint { writer.hold(at: heldPoint) } else { writer.heldView = heldView }
            heldPoint = nil
            zoomWriter = writer
        } else {
            let recording = SCRecordingOutputConfiguration()
            recording.outputURL = url
            recording.outputFileType = .mp4
            recording.videoCodecType = .h264

            let output = SCRecordingOutput(configuration: recording, delegate: self)
            try stream.addRecordingOutput(output)
            finished = false
            try await stream.startCapture()
            self.output = output
        }

        self.stream = stream
        segments.append(url)
    }

    private func finishSegment() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()   // throws if the stream already ended; the file is still valid

        await stopSideStreams()
        if let zoomWriter {
            self.zoomWriter = nil
            heldView = zoomWriter.heldView
            await zoomWriter.finish()
            return
        }

        // Wait for the writer to finalize the file; long recordings can take a while.
        for _ in 0..<300 where !finished {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        output = nil
    }

    private func stopSideStreams() async {
        let streams = sideStreams
        sideStreams = []
        for stream in streams { try? await stream.stopCapture() }
    }

    /// Joins the pieces without re-encoding.
    private func stitch(_ urls: [URL]) async throws -> URL {
        let composition = AVMutableComposition()
        var video: AVMutableCompositionTrack?
        var audio: [AVMutableCompositionTrack] = []
        var cursor = CMTime.zero

        for url in urls {
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let range = try? await track.load(.timeRange) else { continue }
            if video == nil {
                video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            }
            try video?.insertTimeRange(range, of: track, at: cursor)

            let sounds = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            for (index, sound) in sounds.enumerated() {
                if audio.count <= index,
                   let added = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    audio.append(added)
                }
                guard index < audio.count, let soundRange = try? await sound.load(.timeRange) else { continue }
                let length = CMTimeMinimum(soundRange.duration, range.duration)
                try? audio[index].insertTimeRange(CMTimeRange(start: soundRange.start, duration: length), of: sound, at: cursor)
            }
            cursor = cursor + range.duration
        }

        guard video != nil,
              let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw RecorderError.stitchFailed
        }
        let joined = urls[0].deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        do {
            try await export.export(to: joined, as: .mp4)
        } catch {
            NSLog("Screen-o: joining failed: \(error.localizedDescription)")
            throw RecorderError.stitchFailed
        }
        urls.forEach { try? FileManager.default.removeItem(at: $0) }
        return joined
    }

    private static func even(_ value: CGFloat) -> Int {
        max(2, Int(value.rounded()) / 2 * 2)
    }

    private static func fileSize(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    // MARK: Delegates (called off the main thread)

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            self.onUnexpectedStop?()
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in
            if self.output === recordingOutput { self.finished = true }
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        NSLog("Screen-o: recording failed: \(error.localizedDescription)")
        Task { @MainActor in
            if self.output === recordingOutput { self.finished = true }
        }
    }
}
