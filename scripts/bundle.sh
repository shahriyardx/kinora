#!/bin/bash
# Builds a self-contained Kinora.app (libmpv and its dylibs copied inside). Needs: brew install mpv dylibbundler
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
# Torrent streaming helper (Go). Without Go the app still builds, just without torrent support.
mkdir -p build
if command -v go >/dev/null; then (cd helpers/torrent && go build -o ../../build/kinora-torrent .); else echo "go not found: building without torrent support"; fi
BIN=$(swift build -c release --show-bin-path)/Kinora
APP=build/Kinora.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Kinora"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
[ -f build/kinora-torrent ] && cp build/kinora-torrent "$APP/Contents/Resources/kinora-torrent"
# The bundle id app.lumen.player is kept from the Lumen days so existing users keep their settings, Keychain entry and file associations.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Kinora</string>
  <key>CFBundleDisplayName</key><string>Kinora</string>
  <key>CFBundleIdentifier</key><string>app.lumen.player</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Kinora</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${KINORA_VERSION:-0.1.0}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Video</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>public.movie</string><string>public.audiovisual-content</string></array>
  </dict><dict>
    <key>CFBundleTypeName</key><string>BitTorrent file</string>
    <key>CFBundleTypeExtensions</key><array><string>torrent</string></array>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
  </dict></array>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>Magnet link</string>
    <key>CFBundleURLSchemes</key><array><string>magnet</string></array>
  </dict></array>
</dict></plist>
PLIST
dylibbundler -od -b -x "$APP/Contents/MacOS/Kinora" -d "$APP/Contents/Frameworks" -p @executable_path/../Frameworks >/dev/null
# dylibbundler can add the same rpath twice, and dyld refuses to load such a dylib.
for f in "$APP"/Contents/Frameworks/*.dylib; do
  while [ "$(otool -l "$f" | grep -c 'path @executable_path/../Frameworks/ ')" -gt 1 ]; do
    install_name_tool -delete_rpath @executable_path/../Frameworks/ "$f" 2>/dev/null
  done
  [ "$(otool -l "$f" | grep -c 'path @executable_path/../Frameworks/ ')" -eq 0 ] && install_name_tool -add_rpath @executable_path/../Frameworks/ "$f" 2>/dev/null
done
codesign --force --deep --sign - "$APP"
echo "Built $APP"
