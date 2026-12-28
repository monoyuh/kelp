#!/usr/bin/env bash
# peregrine-base — configuration overlay and boot glue. Everything else in
# the base system arrives through dependencies.
set -euo pipefail

cp -a "$ROOT/base/overlay/." "$STAGE/"
chmod 0755 "$STAGE/etc/peregrine/rc" 2>/dev/null || true
# The kernel falls back to /init when no init= is given.
ln -sfn sbin/init "$STAGE/init"
mkdir -p "$STAGE/root" "$STAGE/var/lib/dive" "$STAGE/var/cache/dive"
echo "peregrine-base: staged $(find "$STAGE" -type f | wc -l) files"
