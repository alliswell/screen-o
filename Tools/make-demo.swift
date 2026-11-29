// Draws the animated demo in the README (docs/demo.gif): pick a window, record, stop, link copied.
// It mirrors the real control bar, picker and result card, drawn frame by frame with SwiftUI.
// Usage: swift Tools/make-demo.swift docs/demo.gif
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

let W: CGFloat = 900, H: CGFloat = 560
let fps = 15.0
let length = 11.6                                   // seconds

let accent = Color(red: 0.93, green: 0.30, blue: 0.24)   // the bar's Record red
let blue = Color(red: 0.04, green: 0.52, blue: 1.0)      // macOS accent, used by the picker
let barFill = Color(red: 0.15, green: 0.15, blue: 0.17)
let wallpaper = Color(red: 0.15, green: 0.19, blue: 0.27)

// MARK: Timeline

func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
func ease(_ x: Double) -> Double { let c = clamp(x); return c * c * (3 - 2 * c) }
func progress(_ t: Double, _ from: Double, _ to: Double) -> Double { ease((t - from) / (to - from)) }
func mix(_ a: CGPoint, _ b: CGPoint, _ p: Double) -> CGPoint {
    CGPoint(x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p)
}

enum T {                                           // when each step happens
    static let modeClick = 1.35
    static let recordClick = 2.75
    static let pickStart = 2.9
    static let windowClick = 4.0
    static let recStart = 4.15
    static let stopClick = 7.7
    static let saved = 8.4
    static let linked = 9.1
}

// Layout of the idle bar, matching ControlBar.swift: 12 pad, 34pt icons, 8pt gaps.
let barY: CGFloat = H - 48
let idleWidth: CGFloat = 490, recWidth: CGFloat = 246
let idleLeft = (W - idleWidth) / 2, recLeft = (W - recWidth) / 2
let windowModeButton = CGPoint(x: idleLeft + 12 + 34 + 8 + 3 + 34 + 2 + 17, y: barY)
let recordButton = CGPoint(x: idleLeft + idleWidth - 12 - 52, y: barY)
let stopButton = CGPoint(x: recLeft + recWidth - 12 - 48, y: barY)
let appWindow = CGRect(x: 170, y: 64, width: 560, height: 340)

/// Where the pointer is at time t.
func cursor(_ t: Double) -> CGPoint {
    let rest = CGPoint(x: 640, y: 300)
    let inWindow = CGPoint(x: 470, y: 230)
    let onChart = CGPoint(x: 600, y: 330)
    switch t {
    case ..<0.6: return rest
    case ..<T.modeClick: return mix(rest, windowModeButton, progress(t, 0.6, T.modeClick - 0.1))
    case ..<1.9: return windowModeButton
    case ..<T.recordClick: return mix(windowModeButton, recordButton, progress(t, 1.9, T.recordClick - 0.15))
    case ..<3.1: return recordButton
    case ..<T.windowClick: return mix(recordButton, inWindow, progress(t, 3.1, T.windowClick - 0.2))
    case ..<5.2: return inWindow
    case ..<6.4: return mix(inWindow, onChart, progress(t, 5.2, 6.2))
    case ..<T.stopClick: return mix(onChart, stopButton, progress(t, 6.7, T.stopClick - 0.15))
    case ..<9.6: return stopButton
    default: return mix(stopButton, CGPoint(x: 790, y: 250), progress(t, 9.6, 10.4))
    }
}

func clicked(_ t: Double) -> Double? {             // 0…1 through a click ripple, if one is showing
    for c in [T.modeClick, T.recordClick, T.windowClick, T.stopClick] where t >= c && t < c + 0.35 {
        return (t - c) / 0.35
    }
    return nil
}

// MARK: Pieces

struct Icon: View {
    let symbol: String
    var active = false
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .frame(width: 34, height: 34)
            .background(active ? Color.white.opacity(0.92) : Color.clear, in: Circle())
            .foregroundStyle(active ? Color.black : Color.white)
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white).frame(width: 16, height: 34)
    }
}

struct Pill<Content: View>: View {
    let width: CGFloat
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 8) { content }
            .padding(.horizontal, 12)
            .frame(width: width, height: 56)
            .background(Capsule().fill(barFill.opacity(0.96)).shadow(color: .black.opacity(0.35), radius: 14, y: 6))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    }
}

struct RedButton: View {
    let symbol: String
    let text: String
    let width: CGFloat
    var body: some View {
        HStack(spacing: 6) { Image(systemName: symbol); Text(text).monospacedDigit() }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: width, height: 38)
            .background(accent, in: Capsule())
    }
}

struct Spinner: View {
    let t: Double
    var body: some View {
        Circle().trim(from: 0, to: 0.7)
            .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            .frame(width: 15, height: 15)
            .rotationEffect(.degrees(t * 400))
    }
}

struct IdleBar: View {
    let windowMode: Bool
    var body: some View {
        Pill(width: idleWidth) {
            Icon(symbol: "xmark")
            HStack(spacing: 2) {
                Icon(symbol: "desktopcomputer", active: !windowMode)
                Icon(symbol: "macwindow", active: windowMode)
                Icon(symbol: "rectangle.dashed")
            }
            .padding(3)
            .background(Color.white.opacity(0.1), in: Capsule())
            HStack(spacing: 0) { Icon(symbol: "video.fill"); Chevron() }
            HStack(spacing: 0) { Icon(symbol: "mic.fill"); Chevron() }
            Icon(symbol: "folder")
            Icon(symbol: "ellipsis")
            RedButton(symbol: "record.circle.fill", text: "Record", width: 104)
        }
    }
}

struct RecordingBar: View {
    let seconds: Int
    var body: some View {
        Pill(width: recWidth) {
            Icon(symbol: "pause.fill")
            Icon(symbol: "arrow.counterclockwise")
            Icon(symbol: "trash")
            RedButton(symbol: "stop.fill", text: "0:0\(seconds)", width: 96)
        }
    }
}

struct SavingBar: View {
    let t: Double
    var body: some View {
        Pill(width: 140) {
            Spinner(t: t)
            Text("Saving…").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
        }
    }
}

struct Hint: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.black.opacity(0.82), in: Capsule())
            .fixedSize()
    }
}

/// A plain document window standing in for whatever you'd record.
struct AppWindow: View {
    let chart: Double                              // 0…1, how far the bars have grown
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(white: 0.93)
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34))
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18))
                    Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25))
                    Spacer()
                }
                .frame(height: 12).padding(.leading, 14)
                Text("Launch Plan").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(white: 0.3))
            }
            .frame(height: 34)
            HStack(alignment: .top, spacing: 26) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Q1 Launch Plan").font(.system(size: 22, weight: .bold)).foregroundStyle(Color(white: 0.12))
                    ForEach([210.0, 180, 196, 120], id: \.self) { w in
                        Capsule().fill(Color(white: 0.85)).frame(width: w, height: 9)
                    }
                    Capsule().fill(Color(white: 0.85)).frame(width: 160, height: 9).padding(.top, 10)
                    Capsule().fill(Color(white: 0.85)).frame(width: 196, height: 9)
                }
                HStack(alignment: .bottom, spacing: 14) {
                    ForEach(Array([0.45, 0.62, 0.78, 1.0].enumerated()), id: \.offset) { i, v in
                        let grow = clamp(chart * 1.6 - Double(i) * 0.2)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(i == 3 ? accent : Color(red: 0.36, green: 0.55, blue: 0.95))
                            .frame(width: 34, height: 26 + 160 * v * (0.35 + 0.65 * grow))
                    }
                }
                .frame(height: 200, alignment: .bottom)
            }
            .padding(26)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.white)
        }
        .frame(width: appWindow.width, height: appWindow.height)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white).shadow(color: .black.opacity(0.45), radius: 22, y: 10))
    }
}

struct CameraBubble: View {
    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.55, green: 0.66, blue: 0.80))
            Image(systemName: "person.fill").font(.system(size: 58)).foregroundStyle(Color(red: 0.93, green: 0.95, blue: 0.98))
                .offset(y: 12)
        }
        .frame(width: 112, height: 112)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.white, lineWidth: 3))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }
}

struct ResultCard: View {
    let linked: Bool
    let t: Double
    func action(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
            .frame(maxWidth: .infinity).frame(height: 32)
            .background(Color.white.opacity(0.12), in: Capsule())
            .opacity(linked || title == "Preview" || title == "Show in Finder" ? 1 : 0.45)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Group {
                    if linked {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.green)
                    } else {
                        Spinner(t: t)
                    }
                }
                .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(linked ? "Link copied to clipboard" : "Saving to Drive…")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    Text(linked ? "Plays for viewers as soon as Drive finishes uploading." : "Screen-o 2026-11-29 at 09.41.07.mp4")
                        .font(.system(size: 11)).foregroundStyle(Color(white: 0.7)).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24).background(Color.white.opacity(0.12), in: Circle())
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { action("Open", "arrow.up.right.square"); action("Preview", "play.fill") }
                GridRow { action("Copy Link", "link"); action("Show in Finder", "folder") }
            }
        }
        .padding(14)
        .frame(width: 300)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(barFill.opacity(0.97))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    }
}

struct Pointer: View {
    var body: some View {
        Path { p in
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: 0, y: 17))
            p.addLine(to: CGPoint(x: 4.2, y: 13))
            p.addLine(to: CGPoint(x: 7, y: 19.5))
            p.addLine(to: CGPoint(x: 9.8, y: 18.3))
            p.addLine(to: CGPoint(x: 7.1, y: 12))
            p.addLine(to: CGPoint(x: 12.5, y: 12))
            p.closeSubpath()
        }
        .fill(Color.black)
        .overlay(Path { p in
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: 0, y: 17))
            p.addLine(to: CGPoint(x: 4.2, y: 13))
            p.addLine(to: CGPoint(x: 7, y: 19.5))
            p.addLine(to: CGPoint(x: 9.8, y: 18.3))
            p.addLine(to: CGPoint(x: 7.1, y: 12))
            p.addLine(to: CGPoint(x: 12.5, y: 12))
            p.closeSubpath()
        }.stroke(Color.white, lineWidth: 1.4))
        .frame(width: 14, height: 21)
        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
    }
}

struct MenuBar: View {
    let recordingSeconds: Int?
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: "apple.logo").font(.system(size: 13))
            Text("Launch Plan").font(.system(size: 13, weight: .bold))
            Text("File").font(.system(size: 13))
            Text("Edit").font(.system(size: 13))
            Text("View").font(.system(size: 13))
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: recordingSeconds == nil ? "record.circle" : "record.circle.fill")
                    .foregroundStyle(recordingSeconds == nil ? Color.white : accent)
                if let s = recordingSeconds { Text("0:0\(s)").monospacedDigit() }
            }
            .font(.system(size: 13, weight: .medium))
            Image(systemName: "wifi").font(.system(size: 13))
            Text("Fri 9:41").font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(width: W, height: 26)
        .background(Color.black.opacity(0.3))
    }
}

// MARK: Frame

struct Frame: View {
    let t: Double

    var recording: Bool { t >= T.recStart && t < T.stopClick + 0.05 }
    var seconds: Int { min(3, Int((t - T.recStart) / 1.05)) }
    var picking: Bool { t >= T.pickStart && t < T.recStart }
    var hovering: Bool { picking && cursor(t).x > appWindow.minX && cursor(t).y > appWindow.minY && cursor(t).y < appWindow.maxY }

    var body: some View {
        ZStack(alignment: .topLeading) {
            wallpaper
            Circle().fill(Color(red: 0.24, green: 0.30, blue: 0.45)).frame(width: 520).position(x: 120, y: 520)
            Circle().fill(Color(red: 0.20, green: 0.25, blue: 0.38)).frame(width: 420).position(x: 820, y: 90)

            AppWindow(chart: progress(t, 5.0, 6.8))
                .position(x: appWindow.midX, y: appWindow.midY)

            if recording {
                CameraBubble().position(x: appWindow.maxX - 66, y: appWindow.maxY - 62)
            }

            MenuBar(recordingSeconds: recording ? seconds : nil)

            if picking { pickerOverlay }

            bar.position(x: W / 2, y: barY)

            if let hint = hintText {
                Hint(text: hint).position(x: W / 2, y: barY - 50)
            }

            if t >= T.saved {
                ResultCard(linked: t >= T.linked, t: t)
                    .scaleEffect(0.94 + 0.06 * progress(t, T.saved, T.saved + 0.25))
                    .opacity(progress(t, T.saved, T.saved + 0.25))
                    .position(x: 22 + 150, y: barY - 44 - 72)   // the app uses the corner; lifted clear of the bar here
            }

            if let c = clicked(t) {
                Circle().stroke(Color.white.opacity(0.8 * (1 - c)), lineWidth: 2)
                    .frame(width: 10 + 34 * c, height: 10 + 34 * c)
                    .position(cursor(t))
            }
            Pointer().position(x: cursor(t).x + 7, y: cursor(t).y + 10.5)
        }
        .frame(width: W, height: H)
        .clipped()
    }

    @ViewBuilder var bar: some View {
        if picking {
            EmptyView()
        } else if recording {
            RecordingBar(seconds: seconds)
        } else if t >= T.stopClick && t < T.saved {
            SavingBar(t: t)
        } else {
            IdleBar(windowMode: t >= T.modeClick)
        }
    }

    var hintText: String? {
        switch t {
        case 1.1..<1.9: return "Record one app's window"
        case 2.4..<T.pickStart: return "Pick a window, then record that app (⌃⌥⌘R)"
        case 7.2..<T.stopClick: return "Stop, save and copy the link (⌃⌥⌘R)"
        default: return nil
        }
    }

    @ViewBuilder var pickerOverlay: some View {
        Color.black.opacity(0.2)
        if hovering {
            Rectangle().fill(blue.opacity(0.18))
                .overlay(Rectangle().strokeBorder(blue, lineWidth: 2))
                .overlay(Text("Launch Plan").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.black.opacity(0.6), in: Capsule()))
                .frame(width: appWindow.width, height: appWindow.height)
                .position(x: appWindow.midX, y: appWindow.midY)
        }
        Hint(text: "Click a window to record it  ·  Esc to cancel").position(x: W / 2, y: H - 46)
    }
}

// MARK: Render

guard CommandLine.arguments.count > 1 else { print("usage: make-demo <out.gif>"); exit(1) }
let output = URL(fileURLWithPath: CommandLine.arguments[1])

@MainActor func render(_ t: Double) -> CGImage {
    let renderer = ImageRenderer(content: Frame(t: t).environment(\.colorScheme, .dark))
    renderer.scale = 1
    return renderer.cgImage!
}
func pixels(_ image: CGImage) -> Data { image.dataProvider!.data! as Data }

// Identical frames in a row become one frame with a longer delay, which keeps the file small.
var frames: [(CGImage, Double)] = []
for i in 0..<Int(length * fps) {
    let image = MainActor.assumeIsolated { render(Double(i) / fps) }
    if let last = frames.last, pixels(last.0) == pixels(image) {
        frames[frames.count - 1].1 += 1 / fps
    } else {
        frames.append((image, 1 / fps))
    }
}
frames[frames.count - 1].1 += 1.2                 // linger on the copied link before looping

guard let gif = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, frames.count, nil) else {
    print("can't write \(output.path)"); exit(1)
}
CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for (image, delay) in frames {
    CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
}
guard CGImageDestinationFinalize(gif) else { print("failed to write GIF"); exit(1) }
print("Wrote \(output.path): \(frames.count) frames")
