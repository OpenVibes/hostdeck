#!/bin/sh
# Builds Hostdeck.app and a DMG into dist/. Needs the Swift toolchain (Xcode or the
# Command Line Tools); the icon step needs Pillow and only runs if AppIcon.icns is missing.
set -e
cd "$(dirname "$0")"
VERSION=0.1.0
APP="dist/Hostdeck.app"

python3 gen-agent.py
swift build -c release
if [ ! -f AppIcon.icns ]; then
  python3 make-icon.py
  iconutil -c icns AppIcon.iconset -o AppIcon.icns
  rm -rf AppIcon.iconset
fi

rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Hostdeck "$APP/Contents/MacOS/Hostdeck"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Hostdeck</string>
  <key>CFBundleDisplayName</key><string>Hostdeck</string>
  <key>CFBundleIdentifier</key><string>io.github.openvibes.hostdeck</string>
  <key>CFBundleExecutable</key><string>Hostdeck</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"

STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Hostdeck" -srcfolder "$STAGE" -ov -format UDZO "dist/Hostdeck-$VERSION.dmg" >/dev/null
rm -rf "$STAGE"
ls -lh dist
