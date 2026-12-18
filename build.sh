#!/bin/zsh
# Builds StayAwake.app next to this script.
set -euo pipefail
cd "$(dirname "$0")"

APP="StayAwake.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

# Universal binary: runs on Apple Silicon (arm64) and Intel (x86_64) Macs.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
swiftc -O -target arm64-apple-macos12.0  main.swift -o "$TMP/StayAwake-arm64"
swiftc -O -target x86_64-apple-macos12.0 main.swift -o "$TMP/StayAwake-x86_64"
lipo -create "$TMP/StayAwake-arm64" "$TMP/StayAwake-x86_64" -output "$APP/Contents/MacOS/StayAwake"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>StayAwake</string>
    <key>CFBundleIdentifier</key><string>local.stayawake</string>
    <key>CFBundleExecutable</key><string>StayAwake</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1.0</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>12.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP ($(lipo -archs "$APP/Contents/MacOS/StayAwake"))"

# Zip for GitHub Releases. ditto keeps the app bundle and its signature intact.
rm -f StayAwake.zip
ditto -c -k --norsrc --noextattr --keepParent "$APP" StayAwake.zip
echo "Release zip: $(pwd)/StayAwake.zip"
