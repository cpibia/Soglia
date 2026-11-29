#!/bin/bash
# Prints the build version: VERSION plus the commit count and short hash,
# with "-dirty" for uncommitted changes. Outside git, or before the first
# commit, the build time stands in for the commit so every build differs.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
base="$(tr -d '[:space:]' < "$REPO/VERSION")"
if ! git -C "$REPO" rev-parse --verify --quiet HEAD >/dev/null 2>&1; then
	echo "$base+$(date +%Y%m%d%H%M)"
	exit 0
fi
count="$(git -C "$REPO" rev-list --count HEAD)"
hash="$(git -C "$REPO" rev-parse --short HEAD)"
dirty=""
if [[ -n "$(git -C "$REPO" status --porcelain --untracked-files=no)" ]]; then
	dirty="-dirty"
fi
echo "$base+$count.$hash$dirty"
