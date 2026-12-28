#!/usr/bin/env bash
# dive — the Rust package manager, prebuilt into build/bin by build-packages.
set -euo pipefail

[ -x "$BIN_OUT/dive" ] || { echo "dive: $BIN_OUT/dive missing" >&2; exit 1; }
install -D -m 0755 "$BIN_OUT/dive" "$STAGE/usr/bin/dive"
echo "dive: staged $(du -h "$STAGE/usr/bin/dive" | cut -f1)"
