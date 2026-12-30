#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product pareo
swift build -c release --product PareoDesktop
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'CLI built; macOS required for App bundle.'; exit 0
fi
bin="$(swift build -c release --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d dist/.bundle.XXXXXX)"
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Pareo.app"
mkdir -p "$app/Contents/MacOS"
install -m 755 "$bin/PareoDesktop" "$app/Contents/MacOS/PareoDesktop"
install -m 755 "$bin/pareo" "$app/Contents/MacOS/pareo"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Pareo</string>
<key>CFBundleExecutable</key><string>PareoDesktop</string>
<key>CFBundleIdentifier</key><string>local.penwyp.Pareo</string>
<key>CFBundleShortVersionString</key><string>0.3.0</string>
<key>CFBundleVersion</key><string>3</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Technical document</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>CFBundleTypeExtensions</key><array><string>md</string><string>markdown</string><string>mmd</string><string>mermaid</string><string>txt</string><string>log</string></array>
</dict></array>
</dict></plist>
PLIST
codesign --force --sign - "$app/Contents/MacOS/pareo"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
cp "$app/Contents/MacOS/pareo" "$stage/pareo"
mv -f "$stage/pareo" dist/pareo
rm -rf -- dist/Pareo.app
mv "$app" dist/Pareo.app
echo "dist/Pareo.app; dist/pareo"
