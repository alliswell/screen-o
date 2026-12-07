import AVFoundation
import CoreImage
import ScreenCaptureKit

/// Writes the "follow the pointer" recording. ScreenCaptureKit can't move its capture rectangle
/// while it writes a file, so this takes whole-display frames from the stream, crops each one to
/// a zoomed-in view that glides after the pointer, and encodes the result itself.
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

    private let displayFrame: CGRect     // global Core Graphics points (top-left origin)
    private let output: CGSize           // pixels
    private let zoom: CGFloat
    private let framesPerSecond: Int

    /// Drawn over the zoomed view at the same spot and size it has on the real screen. Set before `begin()`.
    var pinned: PinnedWindow?

    // Everything below is touched only on `queue`.
    private var latest: CVPixelBuffer?
    private var fresh = false
    private var aim: CGPoint?            // where the view is heading, as a 0–1 position on the display
    private var center = CGPoint(x: 0.5, y: 0.5)
    private var lastOrigin: CGPoint?
    private var lastPinnedFrame: CGRect?
    private var lastTick: CFTimeInterval = 0
    private var started = false
    private var timer: DispatchSourceTimer?

    init(url: URL, displayFrame: CGRect, output: (width: Int, height: Int), zoom: CGFloat,
         framesPerSecond: Int, systemAudio: Bool, microphone: Bool) throws {
        self.displayFrame = displayFrame
        self.output = CGSize(width: output.width, height: output.height)
        self.zoom = max(1, zoom)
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
            latest = nil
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
        case .screen:
            // Idle frames carry no image; the last complete one stays on screen.
            if let buffer = sampleBuffer.imageBuffer {
                latest = buffer
                fresh = true
            }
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

    /// Runs at the recording's frame rate, so the view keeps gliding even when nothing on screen changes.
    private func tick() {
        guard let latest, writer.status == .writing else { return }
        let now = CACurrentMediaTime()
        let elapsed = lastTick == 0 ? 0 : min(0.25, now - lastTick)
        lastTick = now
        moveView(elapsed: elapsed)

        let width = CGFloat(CVPixelBufferGetWidth(latest)), height = CGFloat(CVPixelBufferGetHeight(latest))
        let crop = CGSize(width: width / zoom, height: height / zoom)
        // Whole pixels keep text sharp while the view moves.
        let origin = CGPoint(x: ((center.x - 0.5 / zoom) * width).rounded(),
                             y: ((center.y - 0.5 / zoom) * height).rounded())
        let pinnedFrame = pinned?.latest == nil ? nil : pinned?.frame
        guard fresh || origin != lastOrigin || pinned?.fresh == true || pinnedFrame != lastPinnedFrame,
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
            // Same place and proportions as on the display, so it looks as it does in a normal recording.
            let scaleX = output.width / displayFrame.width, scaleY = output.height / displayFrame.height
            let spot = CGRect(x: (pinnedFrame.minX - displayFrame.minX) * scaleX,
                              y: (displayFrame.maxY - pinnedFrame.maxY) * scaleY,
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
            fresh = false
            pinned?.fresh = false
            lastOrigin = origin
            lastPinnedFrame = pinnedFrame
        }
    }

    /// Eases the view toward the pointer. The pointer can roam the middle of the view without
    /// dragging it along, so small movements don't make the picture swim.
    private func moveView(elapsed: CFTimeInterval) {
        guard let location = CGEvent(source: nil)?.location, displayFrame.width > 0, displayFrame.height > 0 else { return }
        let pointer = CGPoint(x: (location.x - displayFrame.minX) / displayFrame.width,
                              y: (location.y - displayFrame.minY) / displayFrame.height)
        let half = 0.5 / zoom            // half the view, as a fraction of the display
        let slack = half * 0.45          // how far the pointer may stray from the middle

        func clamp(_ value: CGFloat) -> CGFloat { min(max(value, half), 1 - half) }
        guard var aim else {
            let start = CGPoint(x: clamp(pointer.x), y: clamp(pointer.y))
            self.aim = start
            center = start
            return
        }
        aim.x = clamp(min(max(aim.x, pointer.x - slack), pointer.x + slack))
        aim.y = clamp(min(max(aim.y, pointer.y - slack), pointer.y + slack))
        self.aim = aim

        let pull = 1 - exp(-elapsed * 5)
        center.x += (aim.x - center.x) * pull
        center.y += (aim.y - center.y) * pull
    }
}
