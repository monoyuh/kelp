#!/usr/bin/env bash
# kelp-net — Rust network manager daemon and CLI, prebuilt into build/bin by
# build-packages.sh.
set -euo pipefail

for bin in kelp-netd kelp-net; do
    [ -x "$BIN_OUT/$bin" ] || { echo "kelp-net: $BIN_OUT/$bin missing" >&2; exit 1; }
    install -D -m 0755 "$BIN_OUT/$bin" "$STAGE/usr/bin/$bin"
done
echo "kelp-net: staged kelp-netd and kelp-net ($(du -ch "$STAGE/usr/bin/kelp-netd" "$STAGE/usr/bin/kelp-net" | tail -1 | cut -f1))"
