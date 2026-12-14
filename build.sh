#!/bin/bash
# Builds JPTalk.app and opens it.
set -euo pipefail
cd "$(dirname "$0")"

echo "Building JPTalk…"
swift build -c release

APP="build/JPTalk.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/JPTalk "$APP/Contents/MacOS/JPTalk"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Local signature so macOS allows microphone access
codesign --force --sign - "$APP"

echo "Done. App is at $APP"
open "$APP"
