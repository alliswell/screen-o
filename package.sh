#!/bin/bash
# Builds a universal (Apple silicon + Intel) Screen-o.app and zips it for a GitHub release.
# Usage: ./package.sh [version]   → dist/Screen-o-<version>.zip
# The app is ad-hoc signed, not notarized, so macOS asks people to approve it on first open.
set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
VERSION="${1:-$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$SRC/Info.plist")}"
WORK="$HOME/Library/Caches/screen-o-package"   # outside Google Drive and the repo
APP="$WORK/Screen-o.app"
OUT="$SRC/dist/Screen-o-$VERSION.zip"

rm -rf "$WORK"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$SRC/dist"

for arch in arm64 x86_64; do
    swiftc -O -target "$arch-apple-macos15.0" -o "$WORK/Screen-o-$arch" "$SRC"/Sources/*.swift
done
lipo -create -output "$APP/Contents/MacOS/Screen-o" "$WORK/Screen-o-arm64" "$WORK/Screen-o-x86_64"

cp "$SRC/Info.plist" "$APP/Contents/Info.plist"
cp "$SRC/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

rm -f "$OUT"
ditto -c -k --keepParent "$APP" "$OUT"
echo "Packaged $OUT ($(lipo -archs "$APP/Contents/MacOS/Screen-o"))"
