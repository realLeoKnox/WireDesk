#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin=$(swift build -c release --show-bin-path)
app=".build/WireDesk.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp "$bin/WireDesk" "$app/Contents/MacOS/"
cp Sources/WireDesk/wiredesk.py "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>WireDesk</string>
<key>CFBundleName</key><string>WireDesk</string>
<key>CFBundleIdentifier</key><string>me.leoknox.WireDesk</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSLocalNetworkUsageDescription</key><string>查找并连接已配对的 Android 设备。</string>
<key>CFBundleIconFile</key><string>WireDesk.icns</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
swift Scripts/Icon.swift
iconutil -c icns .build/WireDesk.iconset -o "$app/Contents/Resources/WireDesk.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" .build/WireDesk-macOS.zip
echo "Built $app ($(uname -m))"
