#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BUILD="$ROOT/build"
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/meerkat-build.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
APP="$STAGING/Meerkat Meter.app"
WIDGET="$APP/Contents/PlugIns/MeerkatWidgets.appex"
mkdir -p "$BUILD" "$BUILD/module-cache"
export CLANG_MODULE_CACHE_PATH="$BUILD/module-cache"
swift build --disable-sandbox --build-system native -debug-info-format none -c release --arch arm64
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin" "$APP/Contents/PlugIns"
BIN_DIR="$(swift build --disable-sandbox --build-system native -debug-info-format none -c release --arch arm64 --show-bin-path)"
cp "$BIN_DIR/MeerkatMeter" "$APP/Contents/MacOS/MeerkatMeter"
cp "$BIN_DIR/MeerkatBridge" "$APP/Contents/Resources/bin/MeerkatBridge"
if [[ "${MEERKAT_BUNDLE_CODEX:-1}" == 1 && -x Resources/vendor/codex ]]; then
  cp Resources/vendor/codex "$APP/Contents/Resources/bin/codex"
  mkdir -p "$APP/Contents/Resources/licenses/codex"
  cp Resources/vendor/codex-licenses/* "$APP/Contents/Resources/licenses/codex/"
fi
cp Resources/App-Info.plist "$APP/Contents/Info.plist"
cp Resources/StatusMark.png "$APP/Contents/Resources/StatusMark.png"
mkdir -p "$APP/Contents/Resources/MenuBarMarks"
cp Resources/MenuBarMarks/*.png "$APP/Contents/Resources/MenuBarMarks/"
xcodebuild -quiet -project scripts/MeerkatWidget.xcodeproj -target MeerkatWidgets -configuration Release SYMROOT="$BUILD/xcode-products" OBJROOT="$BUILD/xcode-intermediates" CODE_SIGNING_ALLOWED=NO build
cp -R "$BUILD/xcode-products/Release/MeerkatWidgets.appex" "$WIDGET"
swift -module-cache-path "$BUILD/module-cache" scripts/icon.swift "$BUILD/icon.png"
mkdir -p "$BUILD/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$BUILD/icon.png" --out "$BUILD/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$BUILD/icon.png" --out "$BUILD/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
python3 scripts/iconset-to-icns.py "$BUILD/AppIcon.iconset" "$APP/Contents/Resources/AppIcon.icns"
xattr -cr "$APP"
codesign --force --sign - --entitlements Resources/Widget.entitlements "$WIDGET"
xattr -cr "$APP"
codesign --force --sign - "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
rm -rf "$BUILD/Meerkat Meter.app"
cp -R "$APP" "$BUILD/Meerkat Meter.app"
xattr -cr "$BUILD/Meerkat Meter.app"
printf 'Built %s\n' "$BUILD/Meerkat Meter.app"
