#!/bin/zsh
# Packages build/DiskCleanerX.app into a drag-to-install disk image and, when possible, notarizes it.
#
# Notarization (so other Macs open it without Gatekeeper warnings) needs:
#   • a "Developer ID Application" certificate in your keychain (Apple Developer Program), and
#   • stored notary credentials, created once with:
#       xcrun notarytool store-credentials maccleaner-notary --apple-id <you@example.com> --team-id <TEAMID>
#     then run:  NOTARY_PROFILE=maccleaner-notary Scripts/make_dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/DiskCleanerX.app
[[ -d "$APP" ]] || ./build.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="build/DiskCleanerX-$VERSION.dmg"

echo "▸ Creating $DMG"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "DiskCleanerX" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

DEVID=$(security find-identity -v -p codesigning 2>/dev/null | grep '"Developer ID Application' | head -1 | awk '{print $2}' || true)
if [[ -z "$DEVID" ]]; then
    echo "✔ $DMG created (not notarized: no Developer ID certificate found)."
    echo "  Other Macs will show a Gatekeeper warning; right-click → Open, or notarize with a Developer ID."
    exit 0
fi

codesign --force --timestamp --sign "$DEVID" "$DMG"
if [[ -z "${NOTARY_PROFILE:-}" ]]; then
    echo "✔ $DMG created and signed. Set NOTARY_PROFILE to also notarize (see the top of this script)."
    exit 0
fi

echo "▸ Notarizing (this can take a few minutes)"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature -v "$DMG"
echo "✔ $DMG is signed, notarized and stapled – ready to share."
