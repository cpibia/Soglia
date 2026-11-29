#!/bin/bash
# Builds bin/Soglia.app and bin/sogliad from the Swift package in app/.
# Needs only the Command Line Tools; both are signed ad hoc for local use.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
APP="$REPO/bin/Soglia.app"
VERSION="${VERSION:-$("$REPO/scripts/version.sh")}"

swift build -c release --package-path "$REPO/app"
BIN_PATH="$(swift build -c release --package-path "$REPO/app" --show-bin-path)"

# Installer only replaces an installed app whose bundle version is lower, so it must always grow.
build_number="$(date +%Y%m%d%H%M)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_PATH/Soglia" "$APP/Contents/MacOS/Soglia"
cp "$REPO/packaging/Soglia-Info.plist" "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "${VERSION%%+*}" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$build_number" "$APP/Contents/Info.plist"
plutil -replace SogliaBuildVersion -string "$VERSION" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

cp "$BIN_PATH/sogliad" "$REPO/bin/sogliad"
codesign --force --sign - --identifier app.soglia.daemon "$REPO/bin/sogliad"
echo "Built $APP and bin/sogliad ($VERSION)"
