#!/bin/bash
# Builds Screen-o and installs it to ~/Applications/Screen-o.app.
# Needs Apple's Command Line Tools (xcode-select --install).
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
BUILD="$HOME/Library/Caches/screen-o-build"   # built outside Google Drive so signing isn't disturbed by sync
APP="$HOME/Applications/Screen-o.app"
IDENTITY="Screenie Local Signing"             # self-signed certificate in the login keychain

rm -rf "$BUILD"
mkdir -p "$BUILD/Screen-o.app/Contents/MacOS" "$BUILD/Screen-o.app/Contents/Resources"

swiftc -O -target "$(uname -m)-apple-macos15.0" \
    -o "$BUILD/Screen-o.app/Contents/MacOS/Screen-o" \
    "$SRC"/Sources/*.swift

cp "$SRC/Info.plist" "$BUILD/Screen-o.app/Contents/Info.plist"
cp "$SRC/AppIcon.icns" "$BUILD/Screen-o.app/Contents/Resources/AppIcon.icns"   # redraw with Tools/make-icon.swift + iconutil

# Signing with the same certificate every time keeps macOS's screen recording, camera
# and microphone permissions across rebuilds. Without it, fall back to ad-hoc signing.
if security find-identity -p codesigning | grep -q "$IDENTITY"; then
    codesign --force --sign "$IDENTITY" "$BUILD/Screen-o.app"
else
    codesign --force --sign - "$BUILD/Screen-o.app"
fi

requirement() { codesign -d -r - "$1" 2>/dev/null | grep designated || true; }
OLD="$( [ -d "$APP" ] && requirement "$APP" || true )"
NEW="$(requirement "$BUILD/Screen-o.app")"

pkill -x Screen-o 2>/dev/null || true
pkill -x Screenie 2>/dev/null || true          # the app's old name
sleep 1
mkdir -p "$HOME/Applications"
rm -rf "$APP" "$HOME/Applications/Screenie.app"
cp -R "$BUILD/Screen-o.app" "$APP"

# If the signature changed, macOS still holds a screen recording grant for the old one:
# the switch looks on but recording is refused. Clear it so macOS asks afresh.
if [ "$OLD" != "$NEW" ]; then
    tccutil reset ScreenCapture com.screenie.recorder >/dev/null 2>&1 || true
    echo "Signature changed: macOS will ask for screen recording permission again."
fi

echo "Installed $APP"
[ "${1:-}" = "--no-open" ] || open "$APP"
