#!/usr/bin/env bash
# kelp-base — configuration overlay and boot glue. Everything else in
# the base system arrives through dependencies.
set -euo pipefail

cp -a "$ROOT/base/overlay/." "$STAGE/"
chmod 0755 "$STAGE/etc/kelp/rc" "$STAGE/etc/kelp/net.sh" \
    "$STAGE/etc/kelp/dev-perms.sh" 2>/dev/null || true
chmod 0600 "$STAGE/etc/shadow" 2>/dev/null || true
# Stamp the release version into the files that mention it.
for f in "$STAGE/etc/os-release" "$STAGE/etc/issue" "$STAGE/etc/motd"; do
    [ -f "$f" ] && sed -i "s/@VERSION@/${PKG_VERSION}/g" "$f"
done
# The kernel falls back to /init when no init= is given.
ln -sfn sbin/init "$STAGE/init"
mkdir -p "$STAGE/root" "$STAGE/var/lib/dive" "$STAGE/var/cache/dive" \
    "$STAGE/var/log"
echo "kelp-base: staged $(find "$STAGE" -type f | wc -l) files"
