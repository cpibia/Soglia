#!/bin/bash
# Builds dist/Soglia-<version>.pkg: the app in /Applications, the daemon and
# its launchd job, and the soglia command. Settings, history and logs are not
# part of the payload, so installing over an existing copy keeps them.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
export VERSION="${VERSION:-$("$REPO/scripts/version.sh")}"
DIST="$REPO/dist"
ROOT="$DIST/root"
APP_DIR="$ROOT/Library/Application Support/Soglia"

"$REPO/scripts/build-app.sh"

rm -rf "$ROOT"
install -d "$ROOT/Applications" "$APP_DIR" "$ROOT/Library/LaunchDaemons"
cp -R "$REPO/bin/Soglia.app" "$ROOT/Applications/"
install -m 755 "$REPO/bin/sogliad" "$APP_DIR/sogliad"
echo "$VERSION" > "$APP_DIR/VERSION"
install -m 644 "$REPO/packaging/app.soglia.daemon.plist" "$ROOT/Library/LaunchDaemons/"

# Extended attributes such as com.apple.provenance would otherwise end up in
# the payload as ._ files.
xattr -cr "$ROOT" 2>/dev/null || true
export COPYFILE_DISABLE=1

# Without this, Installer "relocates" the app to any other copy with the
# same bundle id it finds, such as bin/Soglia.app, instead of /Applications.
COMPONENTS="$DIST/components.plist"
pkgbuild --analyze --root "$ROOT" "$COMPONENTS" >/dev/null
i=0
while plutil -extract "$i" xml1 -o /dev/null "$COMPONENTS" 2>/dev/null; do
	plutil -replace "$i.BundleIsRelocatable" -bool NO "$COMPONENTS"
	i=$((i + 1))
done

PKG="$DIST/Soglia-$VERSION.pkg"
rm -f "$DIST"/Soglia-*.pkg
# pkgbuild prints "write: Permission denied" when it cannot copy the
# com.apple.provenance attribute macOS puts on files built from a terminal;
# the payload is complete without it.
pkgbuild --root "$ROOT" --identifier app.soglia.pkg --version "${VERSION%%+*}" \
	--install-location / --scripts "$REPO/packaging/scripts" \
	--component-plist "$COMPONENTS" --ownership recommended "$PKG" 2> >(grep -v "^write: Permission denied$" >&2) >/dev/null
rm -rf "$ROOT" "$COMPONENTS"
echo "Built $PKG"
