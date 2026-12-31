#!/bin/bash
# Builds and signs dist/ActionGlass.app. Pass --install to put it in /Applications and start it.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-$(cat VERSION)}"
APP=dist/ActionGlass.app
# Ad-hoc signing ("-") works too, but macOS then forgets permissions on every rebuild.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)}"

xcrun --sdk macosx swift build -c release --product ActionGlass
BIN="$(xcrun --sdk macosx swift build -c release --show-bin-path)"

rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ActionGlass" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$(git rev-list --count HEAD 2>/dev/null || echo 1)" "$APP/Contents/Info.plist"
xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" --app-icon AppIcon --platform macosx \
  --target-device mac --minimum-deployment-target 26.0 --output-partial-info-plist dist/icon.plist \
  --output-format human-readable-text --errors --warnings
codesign --force --options runtime --timestamp --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP $VERSION, signed by ${IDENTITY:-nobody (ad hoc)}"

if [[ "${1:-}" == --install ]]; then
  pkill -x ActionGlass || true
  rm -rf /Applications/ActionGlass.app
  ditto "$APP" /Applications/ActionGlass.app
  open /Applications/ActionGlass.app
  echo "Installed in /Applications"
fi
