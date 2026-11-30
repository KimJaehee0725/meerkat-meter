#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build-app.sh"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/meerkat-dmg.XXXXXX")"
DMG="$ROOT/build/Meerkat-Meter.dmg"
OUTPUT="$(mktemp -d "$ROOT/build/.meerkat-image.XXXXXX")"
IMAGE="$(mktemp -d "${TMPDIR:-/tmp}/meerkat-image.XXXXXX")"
trap 'rm -rf "$STAGE" "$OUTPUT" "$IMAGE"' EXIT
cp -R "$ROOT/build/Meerkat Meter.app" "$STAGE/"
xattr -cr "$STAGE/Meerkat Meter.app"
codesign --verify --deep --strict "$STAGE/Meerkat Meter.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname 'Meerkat Meter' -srcfolder "$STAGE" -format UDZO "$IMAGE/Meerkat-Meter.dmg"
hdiutil verify "$IMAGE/Meerkat-Meter.dmg"
cp "$IMAGE/Meerkat-Meter.dmg" "$OUTPUT/Meerkat-Meter.dmg"
mv -f "$OUTPUT/Meerkat-Meter.dmg" "$DMG"
printf 'Created %s\n' "$DMG"
