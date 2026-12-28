#!/usr/bin/env bash
set -euo pipefail

# Build the disk image people download: signed, notarized by Apple, and ready to open.
# Usage:
#   CODESIGN_IDENTITY=<Developer ID Application> NOTARY_PROFILE=<profile> Scripts/release.sh
# Environment:
#   CODESIGN_IDENTITY   Name or SHA-1 of a "Developer ID Application" certificate.
#   NOTARY_PROFILE      Keychain profile made with `xcrun notarytool store-credentials`. Without it the image is
#                       signed but not notarized, which is enough to try it and not enough to publish it.
# The version comes from Support/Info.plist. This script publishes nothing.

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ $# -gt 0 ]]; then
  sed -n '4,11s/^# //p' "$0"
  [[ "$1" == "-h" || "$1" == "--help" ]] && exit 0
  exit 2
fi
if [[ -z "${CODESIGN_IDENTITY:-}" || "$CODESIGN_IDENTITY" == "-" ]]; then
  echo "Error: set CODESIGN_IDENTITY to a Developer ID Application certificate." >&2
  exit 2
fi
if [[ -n "$(git status --porcelain)" ]]; then
  echo "Error: commit or set aside your changes first, so that the image matches a commit." >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)"
OUT="$PWD/dist/release-$VERSION"
APP="$OUT/Open Voice Cursor.app"
IMAGE="$OUT/Open-Voice-Cursor-$VERSION.dmg"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --timeout 30m | tee "$WORK/notary.txt"
  grep -q "status: Accepted" "$WORK/notary.txt" || { echo "Error: Apple did not accept $1." >&2; exit 1; }
}

Scripts/package.sh --out "$OUT"

echo "Signing version $VERSION for distribution..."
codesign --force --options runtime --timestamp --entitlements Support/Release.entitlements \
  --sign "$CODESIGN_IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  # The app gets a ticket of its own, so that it opens without a network once it is out of the image.
  ditto -c -k --keepParent "$APP" "$WORK/app.zip"
  notarize "$WORK/app.zip"
  xcrun stapler staple "$APP"
fi

mkdir "$WORK/image"
ditto "$APP" "$WORK/image/Open Voice Cursor.app"
ln -s /Applications "$WORK/image/Applications"
hdiutil create -quiet -ov -volname "Open Voice Cursor" -srcfolder "$WORK/image" -format UDZO "$IMAGE"
codesign --timestamp --sign "$CODESIGN_IDENTITY" "$IMAGE"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  notarize "$IMAGE"
  xcrun stapler staple "$IMAGE"
  spctl --assess --type open --context context:primary-signature --verbose "$IMAGE"
else
  echo "Not notarized: NOTARY_PROFILE is not set. Do not publish this image."
fi

echo ""
echo "Built from $(git rev-parse --short HEAD)"
shasum -a 256 "$IMAGE"
