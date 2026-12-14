#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h}"
APP="$ROOT/build/Cache Sweeper.app"
BIN="$APP/Contents/MacOS/CacheSweeper"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

swiftc -O -wmo \
  -framework AppKit \
  -o "$BIN" \
  "$ROOT/Sources/ProjectTypes.swift" \
  "$ROOT/Sources/CacheSweeperCore.swift" \
  "$ROOT/Sources/AppDelegate.swift" \
  "$ROOT/Sources/main.swift"

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "Built: $APP"
du -sh "$APP"
