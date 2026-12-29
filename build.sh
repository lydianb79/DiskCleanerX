#!/bin/zsh
# Builds DiskCleanerX.app (universal: Apple Silicon + Intel) into ./build
#
# Signing identity, best first:
#   1. "Developer ID Application" – for distribution (then run Scripts/make_dmg.sh to notarize)
#   2. "Apple Development"
#   3. "DiskCleanerX Local Signing" – create it once with Scripts/setup_signing.sh
#   4. ad-hoc – works, but macOS asks for folder permissions again after every rebuild
set -euo pipefail
cd "$(dirname "$0")"

APP=build/DiskCleanerX.app
VERSION=1.6.0

echo "▸ Running safety tests"
swift test 2>&1 | grep -E "Executed .* tests" | tail -1

echo "▸ Rendering icon"
if [[ ! -f Resources/AppIcon.icns ]]; then
    swift Scripts/make_icon.swift build/AppIcon.iconset Resources/AppIcon-1024.png
    iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
fi

echo "▸ Compiling (release, universal)"
if swift build -c release --arch arm64 --arch x86_64 >/dev/null 2>&1; then
    BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/DiskCleanerX"
else
    echo "  universal build unavailable – building for this Mac only"
    swift build -c release
    BIN=.build/release/DiskCleanerX
fi

echo "▸ Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DiskCleanerX"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>DiskCleanerX</string>
    <key>CFBundleDisplayName</key><string>DiskCleanerX</string>
    <key>CFBundleIdentifier</key><string>com.diskcleanerx.app</string>
    <key>CFBundleExecutable</key><string>DiskCleanerX</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>12</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>DiskCleanerX – safe disk cleanup</string>
</dict>
</plist>
PLIST

IDENTITY="-"
IDENTITY_NAME="ad-hoc"
for pattern in "Developer ID Application" "Apple Development" "DiskCleanerX Local Signing"; do
    hash=$(security find-identity -p codesigning 2>/dev/null | grep -v -e REVOKED -e EXPIRED \
           | grep "\"$pattern" | head -1 | awk '{print $2}' || true)
    if [[ -n "$hash" ]]; then IDENTITY=$hash; IDENTITY_NAME=$pattern; break; fi
done

echo "▸ Signing ($IDENTITY_NAME, hardened runtime)"
EXTRA=()
[[ "$IDENTITY_NAME" == "Developer ID Application" ]] && EXTRA+=(--timestamp)
codesign --force --deep --options runtime "${EXTRA[@]}" --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
touch "$APP"

echo "✔ Built $APP ($VERSION, signed: $IDENTITY_NAME)"
[[ "$IDENTITY_NAME" == "ad-hoc" ]] && echo "  Tip: run Scripts/setup_signing.sh once so macOS remembers permissions across rebuilds."
echo "  Install: cp -R $APP /Applications/   ·   Disk image: Scripts/make_dmg.sh"
