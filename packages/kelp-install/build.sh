#!/usr/bin/env bash
# kelp-install — Rust disk installer, prebuilt into build/bin.
set -euo pipefail

[ -x "$BIN_OUT/kelp-install" ] || { echo "kelp-install: $BIN_OUT/kelp-install missing" >&2; exit 1; }
install -D -m 0755 "$BIN_OUT/kelp-install" "$STAGE/usr/bin/kelp-install"
echo "kelp-install: staged $(du -h "$STAGE/usr/bin/kelp-install" | cut -f1)"
