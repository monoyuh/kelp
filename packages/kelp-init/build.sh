#!/usr/bin/env bash
# kelp-init — Rust PID 1, installed as /sbin/init.
set -euo pipefail

[ -x "$BIN_OUT/kelp-init" ] || { echo "kelp-init: $BIN_OUT/kelp-init missing" >&2; exit 1; }
install -D -m 0755 "$BIN_OUT/kelp-init" "$STAGE/sbin/init"
echo "kelp-init: staged $(du -h "$STAGE/sbin/init" | cut -f1)"
