#!/bin/bash
# Builds the package from the current checkout and installs it: one step to
# install or update the app, the daemon and the command. Asks for the admin
# password once.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
"$REPO/scripts/package.sh"
PKG="$(ls "$REPO"/dist/Soglia-*.pkg)"
sudo installer -pkg "$PKG" -target /
/usr/local/bin/soglia version
