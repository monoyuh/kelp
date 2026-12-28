#!/usr/bin/env bash
# peregrine-install — Rust disk installer, prebuilt into build/bin.
set -euo pipefail

[ -x "$BIN_OUT/peregrine-install" ] || { echo "peregrine-install: $BIN_OUT/peregrine-install missing" >&2; exit 1; }
install -D -m 0755 "$BIN_OUT/peregrine-install" "$STAGE/usr/bin/peregrine-install"
echo "peregrine-install: staged $(du -h "$STAGE/usr/bin/peregrine-install" | cut -f1)"
