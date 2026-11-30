#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/meerkat-codex.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
BASE=https://github.com/openai/codex/releases/download/rust-v0.172.0
RAW=https://raw.githubusercontent.com/openai/codex/rust-v0.172.0
curl -fL --retry 3 "$BASE/codex-package-aarch64-apple-darwin.tar.gz" -o "$TMP/package.tar.gz"
printf '%s  %s\n' 0970016d48209a09c4039139629ed79b4a31c5e3d864e792c043419d98fa6466 "$TMP/package.tar.gz" | shasum -a 256 -c -
tar -xzf "$TMP/package.tar.gz" -C "$TMP" bin/codex
printf '%s  %s\n' f30a99714dc984876864239ef60563949b1e21421a7c9180422f51fd39186bc6 "$TMP/bin/codex" | shasum -a 256 -c -
curl -fL --retry 3 "$RAW/LICENSE" -o "$TMP/LICENSE"
curl -fL --retry 3 "$RAW/NOTICE" -o "$TMP/NOTICE"
printf '%s  %s\n' d17f227e4df5da1600391338865ce0f3055211760a36688f816941d58232d8dc "$TMP/LICENSE" | shasum -a 256 -c -
printf '%s  %s\n' 9d71575ecfd9a843fc1677b0efb08053c6ba9fd686a0de1a6f5382fd3c220915 "$TMP/NOTICE" | shasum -a 256 -c -
mkdir -p "$ROOT/Resources/vendor/codex-licenses"
cp "$TMP/bin/codex" "$ROOT/Resources/vendor/codex"
chmod +x "$ROOT/Resources/vendor/codex"
cp "$TMP/LICENSE" "$TMP/NOTICE" "$ROOT/Resources/vendor/codex-licenses/"
cat > "$ROOT/Resources/vendor/codex-licenses/PROVENANCE.txt" <<'PROVENANCE'
OpenAI Codex CLI 0.172.0, Apple Silicon macOS
Release: https://github.com/openai/codex/releases/tag/rust-v0.172.0
Archive: https://github.com/openai/codex/releases/download/rust-v0.172.0/codex-package-aarch64-apple-darwin.tar.gz
Archive SHA-256: 0970016d48209a09c4039139629ed79b4a31c5e3d864e792c043419d98fa6466
Extracted bin/codex SHA-256: f30a99714dc984876864239ef60563949b1e21421a7c9180422f51fd39186bc6
LICENSE and NOTICE are copied from the rust-v0.172.0 source tag.
The release archive includes separate voice resources, which are not included here.
Individual Rust dependency license notices have not been independently assembled or verified.
PROVENANCE
printf 'Verified Codex 0.172.0. Review third-party dependency notices before release.\n'
