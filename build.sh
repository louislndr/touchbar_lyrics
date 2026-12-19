#!/bin/zsh
# Builds TouchBarLyrics.app into ./build. Usage: ./build.sh [--run]
set -e
cd "$(dirname "$0")"
APP=build/TouchBarLyrics.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/"
swiftc -O -swift-version 5 \
  -import-objc-header Sources/Bridging.h \
  Sources/*.swift \
  -framework AppKit -framework QuartzCore \
  -o "$APP/Contents/MacOS/TouchBarLyrics"
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
if [[ "$1" == "--run" ]]; then
  pkill -x TouchBarLyrics 2>/dev/null || true
  open "$APP"
fi
