# Screen-o: project knowledge

Last updated 2026-12-11, at release 1.0 beta 4.

## What it is
A menu-bar screen recorder for macOS. A floating control bar starts recordings; a camera bubble can sit on top of the screen; finished videos are saved as .mp4 into a Google Drive for desktop folder and the Drive share link is copied to the clipboard.

- Repo: https://github.com/alliswell/screen-o (private), branch `main`
- Latest release: v1.0-beta.4 (pre-release). Older betas are deleted as each new one ships.
- Local checkout: `~/Developer/Screen-o`
- Installed app: `~/Applications/Screen-o.app`

## Features
- Four capture modes: entire screen, one app's window, a selected area, zoom and follow.
- Zoom and follow: the screen zoomed in 125–400% (default 150%) with the pointer kept in the exact middle of the frame. Optional "Zoom In Closer Near Screen Edges" (up to 8x) keeps it centred at the edges. The view follows the pointer across displays. The camera bubble stays pinned in the video at the spot it has on screen.
- With more than one display, entire-screen mode asks which display to record; the camera bubble and countdown move there.
- Camera bubble with shapes, sizes, mirror, border, fill-the-screen.
- Microphone and optional computer audio.
- Pause and resume, restart, discard.
- Countdown (off, 3, 5, 10 s), resolution cap (native, 1080p, 720p), 30 or 60 fps.
- Window mode can draw a solid colour background behind the app.
- Click highlights: a yellow ring drawn on screen at each click while recording.
- Hide desktop icons in recordings.
- Drawing while recording: freehand, arrow and box in four colours, with undo and clear. Marks stay up when drawing is turned off and go when the recording ends. In zoom mode the view holds still from the first stroke until drawing is turned off (`ZoomWriter.hold`), so clicking the pencil doesn't freeze the view on the bar.
- The folder button on the bar switches between recent save folders.
- Recent Recordings in the menu (entries whose files are gone are pruned).
- Shortcuts: Control-Option-Command-R record/stop, Control-Option-Command-P pause, Control-Option-Command-A draw. While drawing, Esc stops and Command-Z undoes.

## Build, install, release
- `./build.sh` builds with swiftc into `~/Library/Caches/screen-o-build`, installs `~/Applications/Screen-o.app`, quits the running copy and opens the new one (`--no-open` skips opening).
- `./package.sh 1.0-beta.N` builds a universal (arm64 + x86_64), ad-hoc signed zip at `dist/Screen-o-1.0-beta.N.zip` (dist/ is git-ignored).
- Not notarized: first open needs System Settings → Privacy & Security → Open Anyway. The README's Install section explains it.
- Release: `gh release create v1.0-beta.N dist/Screen-o-1.0-beta.N.zip --title "Screen-o 1.0 beta N" --prerelease --target main --notes-file <notes>`. Notes follow the same shape each time: one-line summary, Download, First open, then New / Fixed lists.
- Bump `CFBundleVersion` in Info.plist for each beta (it is 4 at beta 4). `CFBundleShortVersionString` stays 1.0.
- The signing identity named in build.sh ("Screenie Local Signing") does not exist on the machines; builds fall back to ad-hoc signing.

## Source layout (Sources/)
| File | Role |
| --- | --- |
| `main.swift` | Starts the app |
| `AppDelegate.swift` | Menu-bar item, record/pause/stop/discard/restart flow, saving, recents, quitting safely |
| `AppState.swift` | `CaptureMode`, `Phase`, `Resolution`, settings stored in UserDefaults, `FloatingPanel` |
| `ControlBar.swift` | The floating bar (SwiftUI) and its options menu |
| `Recorder.swift` | ScreenCaptureKit capture. `CaptureTarget` (screen, area, window, zoom) and `CaptureOptions` |
| `ZoomWriter.swift` | Zoom mode's own video writer: `DisplayFeed`, `PinnedWindow`, `ZoomWriter` |
| `ClickHighlighter.swift` | The on-screen click ring |
| `Annotator.swift` | Drawing on screen while recording: one see-through window per display |
| `CameraBubble.swift`, `CameraSettings.swift` | Camera bubble and its settings |
| `Pickers.swift` | Full-screen overlays for picking an area, a window or a display |
| `Countdown.swift`, `ResultPanel.swift`, `HotKeys.swift`, `DriveLink.swift` | Countdown, result card, global shortcuts, Drive share link |

Other: `Info.plist`, `AppIcon.icns`, `Tools/make-demo.swift` (draws `docs/demo.gif`), `Tools/make-gif.swift`, `Tools/make-icon.swift`, `Screen-o.html` (a separate, simpler Claude-artifact version the Swift app does not use).

## How recording works
- Screen, area and window modes: one `SCStream` with an `SCRecordingOutput` writing H.264 .mp4. Each pause ends a file; stop joins the pieces with an `AVMutableComposition` passthrough export.
- Zoom mode cannot use `SCRecordingOutput`: calling `updateConfiguration` to move `sourceRect` ends the recording file immediately. Instead every display is captured as whole frames through `SCStreamOutput`; `ZoomWriter` crops each frame to the view around the pointer with Core Image and encodes with `AVAssetWriter`. A timer at the recording's frame rate drives it so the view moves even when the screen is otherwise still. Audio sample buffers go to separate AAC tracks (system audio, microphone).
- The camera bubble in zoom mode is excluded from the display capture, captured as its own window, and composited over the view.

## Things learned the hard way
- `SCStreamConfiguration.backgroundColor` is an `assign` property. Hold the `CGColor` in a stored property or the app crashes after the countdown (this was the M2 MacBook Pro crash).
- Single-window capture keeps transparency only without `scalesToFit`; with it the bubble gets a black square. Frames are also tagged opaque, so `kCVImageBufferAlphaChannelIsOpaque` is set to false before Core Image uses them.
- ScreenCaptureKit's `showMouseClicks` drew nothing in practice; the app draws its own ring instead.
- The share link comes from the Drive for desktop extended attribute `com.google.drivefs.item-id#S` on the saved file.
- Floating panels can end up off screen after display changes; `FloatingPanel.keepOnScreen()` pulls them back on show and on screen-parameter changes.
- If the save folder is missing, recordings fall back to `~/Movies`.
- Quitting while recording saves first (`applicationShouldTerminate` returns `.terminateLater`).
- Rebuilding with a different signature can make macOS ask for screen-recording permission again.

## Known gaps
- Most recent features were verified through test harnesses that drive `Recorder` directly, not by full recordings made from the app's own buttons.
- In zoom mode: the pointer disappears behind the camera bubble; resizing the bubble mid-recording crops it until the next recording; a bubble never shown since launch is not pinned if turned on mid-recording; switching displays is a cut, not a slide; the external display can look softer than a Retina one.
- Click rings also flash while a recording is paused.
- The repo is private, so only people with access can download releases.
