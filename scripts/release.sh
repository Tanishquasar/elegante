#!/bin/sh
# Builds dist/Elegante-<version>.dmg: a universal app, an Applications shortcut
# and a background that says what to do. Styling the window needs permission to
# control Finder; SKIP_STYLE=1 leaves it plain.
#
# With a Developer ID, also set SIGN_IDENTITY, and NOTARY_PROFILE (made once with
# `xcrun notarytool store-credentials`) to have Apple notarize the image.
set -eu
cd "$(dirname "$0")/.."
: "${VERSION:=1.0}" "${ARCHS:=arm64 x86_64}" "${SIGN_IDENTITY:=-}"
export VERSION ARCHS SIGN_IDENTITY

sh scripts/bundle.sh

stage=.build/dmg
rm -rf "$stage" && mkdir -p "$stage/.background" dist
cp -R Elegante.app "$stage/"
ln -s /Applications "$stage/Applications"
tiffutil -cathidpicheck .build/art/background.png .build/art/background@2x.png -out "$stage/.background/background.tiff"

image="dist/Elegante-$VERSION.dmg"
draft=.build/draft.dmg
rm -f "$image" "$draft"
hdiutil create -srcfolder "$stage" -volname Elegante -fs HFS+ -format UDRW -size 60m "$draft" >/dev/null

if [ -z "${SKIP_STYLE:-}" ]; then
    if [ -d /Volumes/Elegante ]; then echo "Eject the Elegante disk first." >&2; exit 1; fi
    hdiutil attach "$draft" -noautoopen -readwrite >/dev/null
    osascript <<'SCRIPT' || echo "Finder styling failed; the image is left plain." >&2
tell application "Finder"
    tell disk "Elegante"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 140, 860, 568}
        set options to the icon view options of container window
        set arrangement of options to not arranged
        set icon size of options to 112
        set text size of options to 13
        set background picture of options to file ".background:background.tiff"
        set position of item "Elegante.app" of container window to {180, 195}
        set position of item "Applications" of container window to {480, 195}
        update without registering applications
        delay 1
        close
        -- Finder first saves the window as wide as it was with a sidebar, so
        -- it is opened and sized once more.
        open
        delay 1
        set toolbar visible of container window to false
        set sidebar width of container window to 0
        set the bounds of container window to {200, 140, 861, 568}
        delay 1
        set the bounds of container window to {200, 140, 860, 568}
        delay 2
        close
    end tell
end tell
SCRIPT
    sync
    hdiutil detach /Volumes/Elegante >/dev/null
    # Once Finder has let go of it.
    mnt="$PWD/.build/mnt"
    mkdir -p "$mnt"
    hdiutil attach "$draft" -nobrowse -readwrite -mountpoint "$mnt" >/dev/null
    python3 -I scripts/dmg-tidy.py "$mnt/.DS_Store"
    hdiutil detach "$mnt" >/dev/null
fi

hdiutil convert "$draft" -format UDZO -o "$image" >/dev/null
rm -f "$draft"

if [ "$SIGN_IDENTITY" != "-" ]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$image"
    if [ -n "${NOTARY_PROFILE:-}" ]; then
        xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$image"
    fi
fi
echo "Built $image"
