# Screen-o

A small macOS screen recorder that floats above your desktop. It saves each video into a Google Drive folder you choose and copies the share link to your clipboard the moment you stop.

## Features

- **Three capture modes:** the entire screen, one app's window, or a selected area.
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

## Requirements

- macOS 15 or later
- Apple's Command Line Tools, to build: `xcode-select --install`
- Google Drive for desktop, if you want share links

## Build and install

```bash
./build.sh
```

This compiles the sources, signs the app, installs it to `~/Applications/Screen-o.app` and opens it. Pass `--no-open` to skip opening it. The script quits a running copy first, so don't run it mid-recording.

On first launch macOS asks for screen recording, camera and microphone access.

### Signing and permissions

If a self-signed code signing certificate named `Screenie Local Signing` exists in your login keychain, the build signs with it, which lets macOS keep its permission grants across rebuilds. Without it the build falls back to ad-hoc signing, and macOS may ask for screen recording permission again after a rebuild.

The certificate name and the bundle identifier (`com.screenie.recorder`) keep the app's original name, Screenie, so that existing permissions and saved settings carry over.

## Project layout

| Path | What it is |
| --- | --- |
| `Sources/` | The Swift app: recorder, control bar, camera bubble, pickers, hotkeys |
| `Info.plist` | App bundle metadata and permission prompts |
| `build.sh` | Builds, signs and installs the app |
| `AppIcon.icns` | The app icon |
| `Tools/make-icon.swift` | Redraws the icon as `AppIcon.iconset` (convert with `iconutil`) |
| `Screen-o.html` | A separate, simpler version of the recorder built as a Claude artifact (see below) |

### The artifact version

`Screen-o.html` is a single-file version of Screen-o that runs as a Claude artifact and installs as an app from the Claude desktop app on a Mac. The Swift app doesn't use it, and `build.sh` doesn't touch it.

It is more basic than the Swift app: it records the screen, a window or an area with the microphone by driving macOS's built-in `screencapture`, saves `.mov` files, and copies the Drive link in the same way. It has no camera bubble, pause, or quality options, and its shortcut is ⌥⇧R.
