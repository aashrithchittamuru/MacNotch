#!/bin/bash
# Builds MacNotch in Release and packages it as dist/MacNotch-<version>.dmg.
#
# No Apple Developer account is needed. The app is signed with the self-signed
# "MacNotch Local Signing" certificate if it's in your keychain (so macOS keeps
# permissions such as Accessibility across updates), otherwise ad-hoc.
# It is not notarized, so on first launch people allow it once in
# System Settings › Privacy & Security › "Open Anyway" (see README).
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$(pwd)
# Build outside the project: folders like ~/Desktop (iCloud) add Finder metadata
# that code signing rejects.
BUILD="${TMPDIR:-/tmp}/macnotch-release"
DIST="$ROOT/dist"
IDENTITY="MacNotch Local Signing"

if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Utilities/Xcode.app ]; then
    export DEVELOPER_DIR=/Applications/Utilities/Xcode.app/Contents/Developer
fi

# (Self-signed, so it is listed as "not trusted"; codesign can still use it.)
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
    SIGN="$IDENTITY"
else
    echo "Certificate \"$IDENTITY\" not found – signing ad-hoc."
    SIGN="-"
fi

echo "› Building Release…"
rm -rf "$BUILD"
xcodebuild -project MacNotch.xcodeproj -scheme MacNotch -configuration Release \
    -derivedDataPath "$BUILD/DerivedData" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_IDENTITY="$SIGN" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
    build -quiet

APP="$BUILD/DerivedData/Build/Products/Release/MacNotch.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
codesign --verify --deep --strict "$APP"
echo "› Built MacNotch $VERSION (signed: $SIGN)"

echo "› Staging disk image…"
STAGE="$BUILD/dmg"
rm -rf "$STAGE" && mkdir -p "$STAGE"
ditto "$APP" "$STAGE/MacNotch.app"
ln -s /Applications "$STAGE/Applications"

# Window background (1x + 2x in one TIFF so it's sharp on Retina screens).
mkdir -p "$STAGE/.background"
swift scripts/make-dmg-background.swift "$BUILD/bg.png" 1
swift scripts/make-dmg-background.swift "$BUILD/bg@2x.png" 2
tiffutil -cathidpicheck "$BUILD/bg.png" "$BUILD/bg@2x.png" -out "$STAGE/.background/background.tiff" 2>/dev/null

# Volume icon, made from the app icon.
ICONSET="$BUILD/MacNotch.iconset"
mkdir -p "$ICONSET"
cp MacNotch/Assets.xcassets/AppIcon.appiconset/icon_*.png "$ICONSET/"
iconutil -c icns "$ICONSET" -o "$STAGE/.VolumeIcon.icns"

echo "› Creating DMG…"
mkdir -p "$DIST"
RW="$BUILD/rw.dmg"
DMG="$DIST/MacNotch-$VERSION.dmg"
rm -f "$RW" "$DMG"
hdiutil create -quiet -volname "MacNotch" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW"
# Mounted where Finder can see it, so Finder can save the window layout.
MOUNT=$(hdiutil attach -readwrite -noverify -noautoopen "$RW" 2>/dev/null | awk -F'\t' '/\/Volumes\//{print $NF}')
VOLUME=$(basename "$MOUNT")
SetFile -a C "$MOUNT" 2>/dev/null || true   # use the custom volume icon

# Window size, icon positions and background, saved by Finder into the image.
# (The first run asks for permission to control Finder; without it the DMG still
# works, just without the layout.)
if ! osascript <<APPLESCRIPT
tell application "Finder"
    tell disk "$VOLUME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 860, 548}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 112
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.tiff"
        set position of item "MacNotch.app" of container window to {170, 200}
        set position of item "Applications" of container window to {490, 200}
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT
then
    echo "Couldn't lay out the window (Finder automation not allowed) – plain DMG instead."
fi
rm -rf "$MOUNT/.fseventsd"
chmod -Rf go-w "$MOUNT" 2>/dev/null || true
sync
hdiutil detach -quiet "$MOUNT" || { sleep 2; hdiutil detach -force -quiet "$MOUNT"; }
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -f "$RW"
echo "✓ $DMG ($(du -h "$DMG" | cut -f1))"
