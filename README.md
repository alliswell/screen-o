# Screen-o

A small macOS screen recorder that floats above your desktop. It saves each video into a Google Drive folder you choose and copies the share link to your clipboard the moment you stop.

![Screen-o: pick a window, record, stop, and the Drive link is on your clipboard](docs/demo.gif)

> **Beta:** Screen-o 1.0 is in beta. Expect rough edges, and please report problems in Issues.

## Install

1. Download the newest `Screen-o-….zip` from the [Releases page](../../releases) and unzip it.
2. Drag **Screen-o.app** into your **Applications** folder.
3. Open it. macOS will refuse the first time with a message like *"Apple could not verify Screen-o is free of malware"*, because this beta isn't notarized by Apple. To allow it:
   1. Click **Done** (not Move to Trash).
   2. Open **System Settings → Privacy & Security**, scroll down to the message about Screen-o, and click **Open Anyway**.
   3. Confirm with **Open Anyway** and your password or Touch ID.

   Or, from Terminal: `xattr -dr com.apple.quarantine /Applications/Screen-o.app`
4. Screen-o appears in the menu bar and as a floating recorder. Allow **screen recording**, **camera** and **microphone** access when asked. For screen recording, macOS sends you to System Settings: turn on Screen-o, then quit and reopen it.
5. Pick a save folder. Choose one inside your Google Drive (synced by [Google Drive for desktop](https://www.google.com/drive/download/)) if you want share links copied automatically.

Works on macOS 15 Sequoia or later, on Apple silicon and Intel Macs.

### Uninstall

Quit Screen-o from its menu bar item, then delete `/Applications/Screen-o.app`. To clear its settings too: `defaults delete com.screenie.recorder`.

## Features

- **Four capture modes:** the entire screen, one app's window, a selected area, or a zoomed-in view (125–400%) that keeps the pointer in the middle of the frame, optionally zooming in closer near the screen's edges so it stays centred there too.
- **Draw while recording:** click the pencil on the bar to sketch freehand, or add arrows and boxes in four colors. Esc goes back to the normal mouse and leaves the marks up; ⌘Z undoes the last one, and the eraser clears them all. In the zoomed-in view, the picture holds still from your first stroke until you stop drawing.
- **Recent save folders:** click the folder on the bar to switch between folders you've saved into lately, handy for keeping projects apart.
- **Camera bubble:** shows your camera on screen while you record, with a choice of shape and style, optional white border, mirroring, snap-to-corners, and a fill-the-screen toggle.
- **Audio:** microphone, with the option to also record computer audio.
- **Drive links with no sign-in:** when the save folder is synced by Google Drive for desktop, Screen-o reads the file's Drive ID and copies a `drive.google.com` link. Other folders still get the recording, just without a link.
- **Recording controls:** pause and resume, start over, or discard. Optional 3, 5 or 10 second countdown.
- **Quality options:** full resolution, 1080p or 720p, at 30 or 60 frames per second.
- **Polish:** mouse click highlights, hidden desktop icons, and a solid color background behind window recordings.
- **Menu bar item:** start and stop, recent recordings (copy link, open in browser, show in Finder), save folder, and open at login.

Recordings are saved as `.mp4`.

## Keyboard shortcuts

These work from any app.

| Shortcut | Action |
| --- | --- |
| ⌃⌥⌘R | Start recording, or stop and save |
| ⌃⌥⌘P | Pause or resume |
| ⌃⌥⌘A | Start or stop drawing on the screen (while recording) |

## Build from source

Needs macOS 15 or later and Apple's Command Line Tools (`xcode-select --install`).

```bash
./build.sh
```

This compiles the sources, signs the app, installs it to `~/Applications/Screen-o.app` and opens it. Pass `--no-open` to skip opening it. The script quits a running copy first, so don't run it mid-recording.

On first launch macOS asks for screen recording, camera and microphone access.

### Packaging a release

```bash
./package.sh 1.0-beta
```

Builds a universal (Apple silicon + Intel) app and writes `dist/Screen-o-1.0-beta.zip` for attaching to a GitHub release. It's ad-hoc signed, not notarized; notarizing would need an Apple Developer ID.

### Signing and permissions

If a self-signed code signing certificate named `Screenie Local Signing` exists in your login keychain, the build signs with it, which lets macOS keep its permission grants across rebuilds. Without it the build falls back to ad-hoc signing, and macOS may ask for screen recording permission again after a rebuild.

The certificate name and the bundle identifier (`com.screenie.recorder`) keep the app's original name, Screenie, so that existing permissions and saved settings carry over.

## Project layout

| Path | What it is |
| --- | --- |
| `Sources/` | The Swift app: recorder, control bar, camera bubble, pickers, hotkeys |
| `Info.plist` | App bundle metadata and permission prompts |
| `build.sh` | Builds, signs and installs the app on this Mac |
| `package.sh` | Builds the universal release zip |
| `AppIcon.icns` | The app icon |
| `Tools/make-demo.swift` | Draws the animated demo, `docs/demo.gif` (`swift Tools/make-demo.swift docs/demo.gif`) |
| `Tools/make-gif.swift` | Turns a screen recording into a GIF |
| `Tools/make-icon.swift` | Redraws the icon as `AppIcon.iconset` (convert with `iconutil`) |
| `Screen-o.html` | A separate, simpler version of the recorder built as a Claude artifact (see below) |

### The artifact version

`Screen-o.html` is a single-file version of Screen-o that runs as a Claude artifact and installs as an app from the Claude desktop app on a Mac. The Swift app doesn't use it, and `build.sh` doesn't touch it.

It is more basic than the Swift app: it records the screen, a window or an area with the microphone by driving macOS's built-in `screencapture`, saves `.mov` files, and copies the Drive link in the same way. It has no camera bubble, pause, or quality options, and its shortcut is ⌥⇧R.
