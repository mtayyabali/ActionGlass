#!/bin/bash
# Tests, builds and packages the version in VERSION, then publishes it as a GitHub release.
# Pass --package-only to stop after making the disk image.
#
# To notarize, store credentials once and name the profile in NOTARY_PROFILE:
#   xcrun notarytool store-credentials ActionGlass --apple-id <you> --team-id F9T6D5ZU5A
#   NOTARY_PROFILE=ActionGlass scripts/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(cat VERSION)"
TAG="v$VERSION"
DMG="dist/ActionGlass-$VERSION.dmg"

if [[ "${1:-}" != --package-only ]]; then
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first."; exit 1; }
  git fetch -q origin
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "Push main first."; exit 1; }
  if gh release view "$TAG" >/dev/null 2>&1; then echo "$TAG exists. Raise VERSION."; exit 1; fi
fi

xcrun --sdk macosx swift test
scripts/build.sh

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto dist/ActionGlass.app "$STAGE/ActionGlass.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "ActionGlass $VERSION" -srcfolder "$STAGE" -format UDZO -fs APFS "$DMG"
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)}"
[[ -z "$IDENTITY" ]] || codesign --timestamp --sign "$IDENTITY" "$DMG"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
else
  echo "Not notarized: NOTARY_PROFILE is not set."
fi
(cd dist && shasum -a 256 "ActionGlass-$VERSION.dmg" > "ActionGlass-$VERSION.dmg.sha256")
echo "Packaged $DMG"

[[ "${1:-}" == --package-only ]] && exit 0
gh release create "$TAG" "$DMG" "$DMG.sha256" --target "$(git rev-parse HEAD)" --title "ActionGlass $VERSION" --generate-notes \
  --notes "Open the disk image and drag ActionGlass to Applications. Needs macOS 26 or later on Apple silicon."
