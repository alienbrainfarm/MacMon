#!/bin/bash
# Builds MacMon.app and installs it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"
SRC=..
OUT=build/MacMon.app
rm -rf build && mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"

echo "› Compiling"
swiftc -O -o "$OUT/Contents/MacOS/MacMon" MacMon.swift \
  -framework AppKit -framework WebKit -framework ServiceManagement

echo "› Icon"
swiftc -o build/make_icon make_icon.swift -framework AppKit
build/make_icon build/icon.png
mkdir -p build/MacMon.iconset
for sz in 16 32 128 256 512; do
  sips -z $sz $sz build/icon.png --out build/MacMon.iconset/icon_${sz}x${sz}.png >/dev/null
  sips -z $((sz*2)) $((sz*2)) build/icon.png --out build/MacMon.iconset/icon_${sz}x${sz}@2x.png >/dev/null
done
iconutil -c icns build/MacMon.iconset -o "$OUT/Contents/Resources/MacMon.icns"

cp "$SRC/server.py" "$SRC/index.html" "$OUT/Contents/Resources/"

cat > "$OUT/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>MacMon</string>
  <key>CFBundleDisplayName</key><string>MacMon</string>
  <key>CFBundleIdentifier</key><string>local.macmon.menubar</string>
  <key>CFBundleExecutable</key><string>MacMon</string>
  <key>CFBundleIconFile</key><string>MacMon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppTransportSecurity</key>
  <dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict>
</plist>
PLIST

echo "› Signing (ad hoc)"
codesign --force --deep -s - "$OUT"

echo "› Installing to ~/Applications"
mkdir -p ~/Applications
pkill -x MacMon 2>/dev/null && sleep 1 || true
rm -rf ~/Applications/MacMon.app
cp -R "$OUT" ~/Applications/
echo "Done: ~/Applications/MacMon.app"
