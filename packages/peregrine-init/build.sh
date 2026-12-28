#!/usr/bin/env bash
# peregrine-init — Rust PID 1, installed as /sbin/init.
set -euo pipefail

[ -x "$BIN_OUT/peregrine-init" ] || { echo "peregrine-init: $BIN_OUT/peregrine-init missing" >&2; exit 1; }
install -D -m 0755 "$BIN_OUT/peregrine-init" "$STAGE/sbin/init"
echo "peregrine-init: staged $(du -h "$STAGE/sbin/init" | cut -f1)"
