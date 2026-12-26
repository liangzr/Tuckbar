#!/bin/bash
# Builds and signs Tuckbar.app into ~/Applications, or into $DEST if set.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${DEST:-$HOME/Applications}/Tuckbar.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
[ -f "$ROOT/AppIcon.icns" ] && cp "$ROOT/AppIcon.icns" "$APP/Contents/Resources/"
swiftc -O ${TESTING:+-D TESTING} -swift-version 5 -target arm64-apple-macos26.0 "$ROOT"/Sources/*.swift -o "$APP/Contents/MacOS/Tuckbar"
"$ROOT/scripts/sign.sh" "$APP"
