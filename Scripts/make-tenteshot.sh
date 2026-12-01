#!/usr/bin/env bash
# Builds build/TenteShot.app: a tiny app that runs screencapture as itself.
# Claude Code's shell cannot get Screen Recording permission (its process is
# "disclaimed" from the Claude app), but an app opened with `open` can.
# Build once: a rebuilt binary is a new app to macOS and needs permission again.
#   open -W -n build/TenteShot.app --args -x -R 355,0,760,300 /tmp/notch.png
set -euo pipefail
cd "$(dirname "$0")/.."
B=build/TenteShot.app
mkdir -p "$B/Contents/MacOS"
SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}" \
  swiftc -O Scripts/tenteshot.swift -o "$B/Contents/MacOS/TenteShot"
cat > "$B/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.parobita.tenteshot</string>
<key>CFBundleName</key><string>TenteShot</string>
<key>CFBundleExecutable</key><string>TenteShot</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - --identifier com.parobita.tenteshot "$B"
echo "built $B"
