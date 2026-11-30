#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT/build/Meerkat Meter.app}"
WIDGET="$APP/Contents/PlugIns/MeerkatWidgets.appex"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
[[ -d "$APP" && -d "$WIDGET" ]] || fail 'App or widget bundle is missing.'
codesign --verify --deep --strict "$APP" || fail 'Bundle signature verification failed.'
for mark in Claude Codex LiteLLM; do
    [[ -s "$APP/Contents/Resources/MenuBarMarks/$mark.png" ]] || fail "$mark menu bar mark missing."
done
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")" == 'dev.meerkatmeter.app' ]] || fail 'Unexpected app identifier.'
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$WIDGET/Contents/Info.plist")" == 'dev.meerkatmeter.app.widgets' ]] || fail 'Unexpected widget identifier.'
[[ "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")" == '15.0' ]] || fail 'Unexpected deployment target.'
/usr/libexec/PlistBuddy -c 'Print :CFBundleURLTypes:0:CFBundleURLSchemes:0' "$APP/Contents/Info.plist" | grep -qx meerkatmeter || fail 'Refresh URL scheme missing.'
WIDGET_BIN="$WIDGET/Contents/MacOS/MeerkatWidgets"
file "$WIDGET_BIN" | grep -q arm64 || fail 'Widget is not Apple Silicon.'
vtool -show-build "$WIDGET_BIN" | grep -Eq 'minos[[:space:]]+15\.0' || fail 'Widget deployment target is not macOS 15.'
vtool -show-build "$WIDGET_BIN" | grep -Eq 'sdk[[:space:]]+[0-9]' || fail 'Widget SDK build metadata missing.'
nm -m "$WIDGET_BIN" | grep -E '(^|[[:space:]])_NSExtensionMain([[:space:]]|$)' >/dev/null || fail 'Widget lacks the native extension entry point.'
METADATA="$WIDGET/Contents/Resources/Metadata.appintents/extract.actionsdata"
[[ -f "$METADATA" ]] && rg -q '"RefreshIntent"' "$METADATA" && rg -q '"UsageConfigurationIntent"' "$METADATA" || fail 'Widget App Intents metadata missing.'
VENDOR="$APP/Contents/Resources/bin/codex"
if [[ "${MEERKAT_PUBLIC_PREVIEW:-0}" == 1 ]]; then
    [[ ! -e "$VENDOR" ]] || fail 'Public preview must use a separately installed Codex CLI.'
else
    [[ -x "$VENDOR" ]] || fail 'Codex binary missing. Run scripts/fetch-codex.sh.'
    printf '%s  %s\n' f30a99714dc984876864239ef60563949b1e21421a7c9180422f51fd39186bc6 "$VENDOR" | shasum -a 256 -c - >/dev/null || fail 'Codex binary digest mismatch.'
    for name in LICENSE NOTICE PROVENANCE.txt; do [[ -s "$APP/Contents/Resources/licenses/codex/$name" ]] || fail "Codex $name missing."; done
    [[ "$(shasum -a 256 "$APP/Contents/Resources/licenses/codex/LICENSE" | cut -d ' ' -f 1)" == d17f227e4df5da1600391338865ce0f3055211760a36688f816941d58232d8dc ]] || fail 'Codex LICENSE digest mismatch.'
    [[ "$(shasum -a 256 "$APP/Contents/Resources/licenses/codex/NOTICE" | cut -d ' ' -f 1)" == 9d71575ecfd9a843fc1677b0efb08053c6ba9fd686a0de1a6f5382fd3c220915 ]] || fail 'Codex NOTICE digest mismatch.'
fi
if rg -l --hidden --glob '!Resources/vendor/**' --glob '!build/**' --glob '!.build/**' --glob '!.git/**' --glob '!scripts/check-release.sh' --glob '!DSBA Lab Server Dashboard_files/**' '(sk-ant-[A-Za-z0-9_-]{20,}|sk-proj-[A-Za-z0-9_-]{20,}|-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----)' "$ROOT" >/dev/null; then fail 'Possible secret in source. Inspect locally before release.'; fi
printf 'Automated checks passed. This scan only detects selected secret patterns.\n'
if [[ "${MEERKAT_PUBLIC_PREVIEW:-0}" == 1 ]]; then
    printf 'Public preview. Separate-Mac manual QA is required for the stable release.\n'
    exit 0
fi
RECORD="${MEERKAT_MANUAL_QA_RECORD:-}"
[[ -n "$RECORD" && -f "$RECORD" ]] || fail 'Manual QA required. Set MEERKAT_MANUAL_QA_RECORD to the completed evidence JSON described in docs/packaging.md.'
python3 - "$RECORD" <<'PYQA' || fail 'Manual QA record incomplete or invalid.'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f: record = json.load(f)
required = ("installed_dmg", "widget_registration", "profile_selection", "refresh_button", "app_restart", "wake", "dependency_notices")
if not all(isinstance(record.get(key), str) and record[key].strip() for key in required):
    raise SystemExit("Each QA item must contain a non-empty evidence description.")
PYQA
printf 'Manual QA record supplied. Its evidence has not been independently verified by this script.\n'
