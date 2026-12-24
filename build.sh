#!/bin/bash
# MacGlance'ı release olarak derler ve dist/MacGlance.app paketini kurar.
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="MacGlance"
BUNDLE_ID="com.smtbcn.macglance"
VERSION="1.0.0"
DIST="dist"
APP="$DIST/$APP_NAME.app"

echo "Derleniyor (release)..."
swift build -c release
BIN="$(swift build -c release --show-bin-path)/$APP_NAME"

echo "Paket hazırlanıyor: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>tr</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>tr</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>MIT Lisansı</string>
</dict>
</plist>
PLIST

echo "Ad-hoc imzalanıyor..."
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

echo "Tamam: $APP"
