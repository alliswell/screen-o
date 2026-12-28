import AVFoundation
import CoreImage
import ScreenCaptureKit

/// Writes the "follow the pointer" recording. ScreenCaptureKit can't move its capture rectangle
/// while it writes a file, so this takes whole-display frames from the stream, crops each one to
/// a zoomed-in view centred on the pointer, and encodes the result itself. Every display is
/// captured, so the view can follow the pointer from one to the next.

/// Latest picture of one display. Frames arrive on the writer's queue.
final class DisplayFeed: NSObject, SCStreamOutput, @unchecked Sendable {
    let frame: CGRect                    // global Core Graphics points (top-left origin)
    fileprivate var latest: CVPixelBuffer?
    fileprivate var fresh = false

    init(frame: CGRect) { self.frame = frame }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Idle frames carry no image; the last complete one stays on screen.
        guard type == .screen, sampleBuffer.isValid, let buffer = sampleBuffer.imageBuffer else { return }
        latest = buffer
        fresh = true
    }
}

/// Latest picture of a window that stays pinned in the zoomed view (the camera bubble).
/// Frames arrive on the writer's queue.
final class PinnedWindow: NSObject, SCStreamOutput, @unchecked Sendable {
    let windowID: CGWindowID
    fileprivate var latest: CVPixelBuffer?
    fileprivate var fresh = false

    init(windowID: CGWindowID) { self.windowID = windowID }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, let buffer = sampleBuffer.imageBuffer else { return }
        // The frames are tagged opaque even though the window's corners are see-through;
        // without this Core Image fills them with black.
        CVBufferSetAttachment(buffer, kCVImageBufferAlphaChannelIsOpaque, kCFBooleanFalse, .shouldNotPropagate)
        latest = buffer
        fresh = true
    }

    /// Where the window is on screen right now, or nil while it's hidden.
    fileprivate var frame: CGRect? {
        guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[CFString: Any]])?.first,
              info[kCGWindowIsOnscreen] as? Bool == true,
              let bounds = info[kCGWindowBounds] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return rect
    }
}

final class ZoomWriter: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "com.screenie.recorder.zoom")

    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var systemAudio: AVAssetWriterInput?
    private var microphone: AVAssetWriterInput?
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private let displayFrame: CGRect     // the display the recording started on, in global points
    private let view: CGSize             // the zoomed view's usual size, in points
    private let output: CGSize           // pixels
    private let zoom: CGFloat
    private let closerAtEdges: Bool
    /// The most the view zooms in when it goes closer at the edges.
    static let closest: CGFloat = 8
    private let framesPerSecond: Int

    /// Drawn over the zoomed view at the same spot and size it has on the real screen. Set before `begin()`.
    var pinned: PinnedWindow?
    /// Every display being captured. Set before `begin()`.
    var displays: [DisplayFeed] = []

    // Everything below is touched only on `queue`.
    private var current: DisplayFeed?    // the display the pointer is on
    private var viewRect = CGRect.zero   // what's shown, in global points
    private var held: CGRect?            // where the view is being kept, while drawing
    private var glide: (from: CGRect, start: CFTimeInterval)?
    private var lastCrop: CGRect?
    private var lastSource: DisplayFeed?
    private var lastPinnedFrame: CGRect?
    private var started = false
    private var timer: DispatchSourceTimer?

    init(url: URL, displayFrame: CGRect, output: (width: Int, height: Int), zoom: CGFloat, closerAtEdges: Bool,
         framesPerSecond: Int, systemAudio: Bool, microphone: Bool) throws {
        self.displayFrame = displayFrame
        self.output = CGSize(width: output.width, height: output.height)
        self.zoom = max(1, zoom)
        view = CGSize(width: displayFrame.width / max(1, zoom), height: displayFrame.height / max(1, zoom))
        self.closerAtEdges = closerAtEdges
        self.framesPerSecond = max(1, framesPerSecond)

        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: output.width,
            AVVideoHeightKey: output.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(1_500_000, output.width * output.height * 4),
                AVVideoExpectedSourceFrameRateKey: self.framesPerSecond,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        video.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: output.width,
            kCVPixelBufferHeightKey as String: output.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        writer.add(video)

        let writer = self.writer
        func audioInput() -> AVAssetWriterInput {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ])
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            return input
        }
        if systemAudio { self.systemAudio = audioInput() }
        if microphone { self.microphone = audioInput() }
        super.init()
    }

    /// Call once capture has started.
    func begin() throws {
        guard writer.startWriting() else { throw writer.error ?? RecorderError.noOutput }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1 / Double(framesPerSecond), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        queue.sync { self.timer = timer }
    }

    /// Finalizes the file. Call after capture has stopped.
    func finish() async {
        let wrote: Bool = queue.sync {
            timer?.cancel()
            timer = nil
            displays.forEach { $0.latest = nil }
            pinned?.latest = nil
            guard started, writer.status == .writing else { return false }
            writer.endSession(atSourceTime: CMClockGetTime(CMClockGetHostTimeClock()))
            video.markAsFinished()
            systemAudio?.markAsFinished()
            microphone?.markAsFinished()
            return true
        }
        if wrote {
            await writer.finishWriting()
        } else {
            writer.cancelWriting()
        }
        if let error = writer.error { NSLog("Screen-o: zoom recording failed: \(error.localizedDescription)") }
    }

    // MARK: Stream output (called on `queue`)

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        switch type {
        case .screen: break   // pictures go to the display feeds
        case .audio: append(sampleBuffer, to: systemAudio)
        case .microphone: append(sampleBuffer, to: microphone)
        @unknown default: break
        }
    }

    private func append(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput?) {
        guard started, writer.status == .writing, let input, input.isReadyForMoreMediaData else { return }
        input.append(sampleBuffer)
    }

    // MARK: Frames

    /// Runs at the recording's frame rate, so the view keeps up with the pointer even when nothing else on screen changes.
    private func tick() {
        guard writer.status == .writing else { return }
        moveView()
        guard let source = current, let latest = source.latest else { return }

        let width = CGFloat(CVPixelBufferGetWidth(latest)), height = CGFloat(CVPixelBufferGetHeight(latest))
        let perPointX = width / source.frame.width, perPointY = height / source.frame.height
        // Whole pixels keep text sharp while the view moves.
        let crop = CGRect(x: ((viewRect.minX - source.frame.minX) * perPointX).rounded(),
                          y: ((viewRect.minY - source.frame.minY) * perPointY).rounded(),
                          width: viewRect.width * perPointX, height: viewRect.height * perPointY)
        let origin = crop.origin
        let pinnedFrame = pinned?.latest == nil ? nil : pinned?.frame
        guard source.fresh || source !== lastSource || crop != lastCrop || pinned?.fresh == true || pinnedFrame != lastPinnedFrame,
              video.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }

        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let frame = made else { return }

        // Core Image counts rows from the bottom.
        var image = CIImage(cvPixelBuffer: latest)
            .transformed(by: CGAffineTransform(translationX: -origin.x, y: -(height - origin.y - crop.height)))
            .transformed(by: CGAffineTransform(scaleX: output.width / crop.width, y: output.height / crop.height))
            .cropped(to: CGRect(origin: .zero, size: output))
        if let pinnedFrame, let picture = pinned?.latest {
            // Same place and proportions as on its display, so it looks as it does in a normal recording.
            let middle = CGPoint(x: pinnedFrame.midX, y: pinnedFrame.midY)
            let home = displays.first { $0.frame.contains(middle) }?.frame ?? displayFrame
            let scaleX = output.width / home.width, scaleY = output.height / home.height
            let spot = CGRect(x: (pinnedFrame.minX - home.minX) * scaleX,
                              y: (home.maxY - pinnedFrame.maxY) * scaleY,
                              width: pinnedFrame.width * scaleX, height: pinnedFrame.height * scaleY)
            let overlay = CIImage(cvPixelBuffer: picture)
            image = overlay
                .transformed(by: CGAffineTransform(scaleX: spot.width / overlay.extent.width, y: spot.height / overlay.extent.height))
                .transformed(by: CGAffineTransform(translationX: spot.minX, y: spot.minY))
                .composited(over: image)
        }
        context.render(image, to: frame, bounds: CGRect(origin: .zero, size: output), colorSpace: colorSpace)

        let time = CMClockGetTime(CMClockGetHostTimeClock())
        if !started {
            writer.startSession(atSourceTime: time)
            started = true
        }
        if adaptor.append(frame, withPresentationTime: time) {
            source.fresh = false
            lastSource = source
            pinned?.fresh = false
            lastCrop = crop
            lastPinnedFrame = pinnedFrame
        }
    }

    /// Stops following and keeps the view where it is, so it doesn't swim about while drawing.
    /// If `point` (global, top-left origin) is out of view, the view goes there first.
    func hold(at point: CGPoint) {
        queue.async { [self] in
            if let held, held.contains(point) { return }
            guard let display = displays.first(where: { $0.frame.contains(point) }) else { return }
            held = view(around: point, on: display.frame)
            startGlide()
        }
    }

    /// Goes back to following the pointer.
    func release() {
        queue.async { [self] in
            guard held != nil else { return }
            held = nil
            startGlide()
        }
    }

    /// The view being held, if any. A new writer takes this over when a paused recording resumes.
    var heldView: CGRect? {
        get { queue.sync { held } }
        set { queue.sync { held = newValue } }
    }

    private func startGlide() {
        guard !viewRect.isEmpty else { return }
        glide = (viewRect, CACurrentMediaTime())
    }

    /// Follows the pointer onto whichever display it's on, unless the view is being held.
    private func moveView() {
        let target: CGRect
        if let held {
            let middle = CGPoint(x: held.midX, y: held.midY)
            current = displays.first { $0.frame.contains(middle) } ?? current
            target = held
        } else {
            guard let location = CGEvent(source: nil)?.location else { return }
            if let under = displays.first(where: { $0.latest != nil && $0.frame.contains(location) }) {
                current = under
            } else if current == nil {
                current = displays.first { $0.latest != nil }
            }
            guard let frame = current?.frame, frame.width > 0, frame.height > 0 else { return }
            target = view(around: location, on: frame)
        }
        viewRect = target

        // Glide into and out of a hold rather than jumping, unless it means changing display.
        guard let (from, start) = glide else { return }
        let progress = (CACurrentMediaTime() - start) / 0.35
        guard progress < 1, current?.frame.contains(CGPoint(x: from.midX, y: from.midY)) == true else {
            glide = nil
            return
        }
        let t = CGFloat(progress * progress * (3 - 2 * progress))
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        viewRect = CGRect(x: mix(from.minX, target.minX), y: mix(from.minY, target.minY),
                          width: mix(from.width, target.width), height: mix(from.height, target.height))
    }

    /// The view with `point` in its exact middle. Near an edge of the display a full-size view would
    /// run off it, so the view either shrinks until it fits (zooming in closer, if that's turned on)
    /// or stops at the edge and lets the point move off centre.
    private func view(around point: CGPoint, on frame: CGRect) -> CGRect {
        let pointer = CGPoint(x: min(max(point.x, frame.minX), frame.maxX),
                              y: min(max(point.y, frame.minY), frame.maxY))

        // A display smaller than the view shows as much as it has.
        var scale = min(1, frame.width / view.width, frame.height / view.height)
        if closerAtEdges {
            let roomX = min(pointer.x - frame.minX, frame.maxX - pointer.x)
            let roomY = min(pointer.y - frame.minY, frame.maxY - pointer.y)
            let least = zoom / max(zoom, Self.closest)
            scale = max(least, min(scale, 2 * roomX / view.width, 2 * roomY / view.height))
        }
        let size = CGSize(width: view.width * scale, height: view.height * scale)
        return CGRect(x: min(max(pointer.x - size.width / 2, frame.minX), frame.maxX - size.width),
                      y: min(max(pointer.y - size.height / 2, frame.minY), frame.maxY - size.height),
                      width: size.width, height: size.height)
    }
}
