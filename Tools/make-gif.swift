// Turns a screen recording into an animated GIF for the README, using only macOS frameworks.
// Usage: swift Tools/make-gif.swift <video> <out.gif> [start=0] [duration=all] [fps=12] [width=960]
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: make-gif <video> <out.gif> [start] [duration] [fps] [width]"); exit(1)
}
let asset = AVURLAsset(url: URL(fileURLWithPath: args[1]))
let output = URL(fileURLWithPath: args[2])
let start = args.count > 3 ? Double(args[3])! : 0
let total = try await asset.load(.duration).seconds
let duration = args.count > 4 ? Double(args[4])! : total - start
let fps = args.count > 5 ? Double(args[5])! : 12
let width = args.count > 6 ? Double(args[6])! : 960

let generator = AVAssetImageGenerator(asset: asset)
generator.appliesPreferredTrackTransform = true
generator.maximumSize = CGSize(width: width, height: width * 10)
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero

let count = max(1, Int(duration * fps))
guard let gif = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, count, nil) else {
    print("can't write \(output.path)"); exit(1)
}
CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary

for i in 0..<count {
    let time = CMTime(seconds: start + Double(i) / fps, preferredTimescale: 600)
    let (image, _) = try await generator.image(at: time)
    CGImageDestinationAddImage(gif, image, frame)
}
guard CGImageDestinationFinalize(gif) else { print("failed to write GIF"); exit(1) }
print("Wrote \(output.path): \(count) frames")
