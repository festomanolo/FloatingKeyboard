#!/bin/bash
# Builds the universal Release app and packs it into build/FloatingKeyboard.dmg.
#
#   ./create-dmg.sh              build, then pack
#   ./create-dmg.sh path/to.app  pack an app that is already built
#
# SIGN_IDENTITY picks the signature. The default "-" is an ad-hoc one: no name or email in the
# download, but macOS asks for "Open Anyway" once. With an Apple "Developer ID Application"
# certificate and notarization that step disappears.
set -euo pipefail
cd "$(dirname "$0")"

NAME=FloatingKeyboard
OUT="$PWD/build/$NAME.dmg"
SIGN="${SIGN_IDENTITY:--}"
WORK=$(mktemp -d)
DEVICE=
cleanup() { [ -z "$DEVICE" ] || hdiutil detach "$DEVICE" -force -quiet || true; rm -rf "$WORK"; }
trap cleanup EXIT

APP="${1:-}"
if [ -z "$APP" ]; then
    echo "Building…"
    xcodebuild -project $NAME.xcodeproj -scheme $NAME -configuration Release -destination 'generic/platform=macOS' \
        -derivedDataPath build/Release ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
        CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= -quiet build
    APP="build/Release/Build/Products/Release/$NAME.app"
fi

echo "Packing…"
mkdir -p "$WORK/disk/.background" build
ditto "$APP" "$WORK/disk/$NAME.app"
xattr -cr "$WORK/disk/$NAME.app"
codesign --force --sign "$SIGN" --entitlements $NAME/$NAME.entitlements "$WORK/disk/$NAME.app"
codesign --verify --deep --strict "$WORK/disk/$NAME.app"
ln -s /Applications "$WORK/disk/Applications"
swift tools/make-dmg-background.swift "$WORK/disk/.background/background.tiff"
cp "$APP/Contents/Resources/AppIcon.icns" "$WORK/disk/.VolumeIcon.icns"

[ ! -e "/Volumes/$NAME" ] || { echo "Eject the $NAME disk first."; exit 1; }
hdiutil create -quiet -srcfolder "$WORK/disk" -volname $NAME -fs HFS+ -format UDRW "$WORK/rw.dmg"
DEVICE=$(hdiutil attach -readwrite -noverify -noautoopen "$WORK/rw.dmg" | awk '/^\/dev\// { print $1; exit }')
SetFile -a C "/Volumes/$NAME"

# Finder stores the window's size, icon places and background on the disk itself.
osascript <<EOF
with timeout of 60 seconds
tell application "Finder"
    tell disk "$NAME"
        open
        set w to container window
        set current view of w to icon view
        set toolbar visible of w to false
        set statusbar visible of w to false
        set pathbar visible of w to false
        set bounds of w to {300, 160, 960, 644}
        set o to icon view options of w
        set arrangement of o to not arranged
        set icon size of o to 128
        set text size of o to 13
        set background picture of o to file ".background:background.tiff"
        set position of item "$NAME.app" of w to {180, 178}
        set position of item "Applications" of w to {480, 178}
        update without registering applications
        delay 2
        close
    end tell
end tell
end timeout
EOF
sync
hdiutil detach "$DEVICE" -quiet
DEVICE=

# Finder stores a window size only if it is given one, but then stores its own default. Correct it.
DEVICE=$(hdiutil attach -readwrite -noverify -nobrowse -mountpoint "$WORK/mnt" "$WORK/rw.dmg" | awk '/^\/dev\// { print $1; exit }')
python3 -I - "$WORK/mnt/.DS_Store" <<'EOF'
import re, sys
path = sys.argv[1]
data = open(path, "rb").read()
def resized(old):
    new = b"{{240, 220}, {660, 484}}"
    if len(new) > len(old[0]): sys.exit("The stored window size is in an unexpected form.")
    return new.ljust(len(old[0]))
data, count = re.subn(rb"\{\{\d+, \d+\}, \{\d+, \d+\}\}", resized, data)
if not count: sys.exit("Finder did not save the window layout.")
open(path, "wb").write(data)
EOF
rm -rf "$WORK/mnt/.fseventsd"
hdiutil detach "$DEVICE" -quiet
DEVICE=

hdiutil convert -quiet -ov "$WORK/rw.dmg" -format ULMO -o "$OUT"
hdiutil verify -quiet "$OUT"
echo "$OUT  $(du -h "$OUT" | cut -f1)"
shasum -a 256 "$OUT"
