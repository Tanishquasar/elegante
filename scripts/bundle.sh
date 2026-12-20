#!/bin/sh
# Builds a release binary and wraps it in Elegante.app.
#   VERSION, BUILD    version shown, and build number
#   ARCHS             e.g. "arm64 x86_64" for a universal binary; default is this Mac's
#   SIGN_IDENTITY     "Developer ID Application: …"; default is an ad-hoc signature
set -eu
cd "$(dirname "$0")/.."
: "${VERSION:=1.0}" "${BUILD:=1}" "${ARCHS:=$(uname -m)}" "${SIGN_IDENTITY:=-}"

# Each build lands in the same place, so it's copied out before the next.
binaries=""
for arch in $ARCHS; do
    swift build -c release --triple "$arch-apple-macosx14.0"
    cp "$(swift build -c release --triple "$arch-apple-macosx14.0" --show-bin-path)/Elegante" ".build/Elegante-$arch"
    binaries="$binaries .build/Elegante-$arch"
done

app=Elegante.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# shellcheck disable=SC2086
lipo -create $binaries -output "$app/Contents/MacOS/Elegante"
strip -x "$app/Contents/MacOS/Elegante"

art=.build/art
rm -rf "$art" && mkdir -p "$art"
swiftc scripts/art.swift -o "$art/draw"
if [ "$SIGN_IDENTITY" = "-" ]; then "$art/draw" "$art" unsigned; else "$art/draw" "$art"; fi
iconutil -c icns "$art/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp CREDITS.md "$app/Contents/Resources/"
# Finder only shows the accented name when it's given as a translation.
mkdir -p "$app/Contents/Resources/en.lproj"
printf 'CFBundleDisplayName = "Élégante";\nCFBundleName = "Élégante";\n' > "$app/Contents/Resources/en.lproj/InfoPlist.strings"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Elegante</string>
    <key>CFBundleIdentifier</key><string>app.elegante.picker</string>
    <key>CFBundleName</key><string>Elegante</string>
    <key>CFBundleDisplayName</key><string>Élégante</string>
    <key>LSHasLocalizedDisplayName</key><true/>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <!-- Without this, malloc keeps the large decode buffers after the picker
         closes, and idle memory sits 100 MB higher. -->
    <key>LSEnvironment</key>
    <dict><key>MallocLargeCache</key><string>0</string></dict>
</dict>
</plist>
PLIST

if [ "$SIGN_IDENTITY" = "-" ]; then
    codesign --force --sign - "$app"
else
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app"
fi
echo "Built $app ($VERSION, $ARCHS)"
