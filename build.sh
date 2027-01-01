#!/bin/bash
# Builds dist/MacVitals.app. Needs only Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
app=dist/MacVitals.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/MacVitals "$app/Contents/MacOS/"
if [ ! -f .build/AppIcon.icns ] || [ scripts/icon.swift -nt .build/AppIcon.icns ]; then
  swift scripts/icon.swift .build/AppIcon.iconset
  iconutil -c icns .build/AppIcon.iconset -o .build/AppIcon.icns
fi
cp .build/AppIcon.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>MacVitals</string>
<key>CFBundleIdentifier</key><string>local.macvitals.app</string>
<key>CFBundleExecutable</key><string>MacVitals</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1.2</string>
<key>CFBundleVersion</key><string>4</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
# Debug details hold the folder paths of the Mac that built the app, so leave them out.
strip -S "$app/Contents/MacOS/MacVitals"
codesign --force --sign - "$app"
echo "Built $PWD/$app"
