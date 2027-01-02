#!/usr/bin/env bash
# kelp-base — configuration overlay and boot glue. Everything else in
# the base system arrives through dependencies.
set -euo pipefail

cp -a "$ROOT/base/overlay/." "$STAGE/"
for f in etc/kelp/rc etc/kelp/udhcpc.script etc/kelp/dev-perms.sh etc/kelp/hw-probe.sh \
         usr/bin/kelp-perf usr/bin/kelp-zram usr/bin/kelp-bench; do
    [ -f "$STAGE/$f" ] || { echo "kelp-base: missing $f" >&2; exit 1; }
    chmod 0755 "$STAGE/$f"
done
for f in etc/kelp/perf.conf etc/kelp/zram.conf; do
    [ -f "$STAGE/$f" ] || { echo "kelp-base: missing $f" >&2; exit 1; }
    chmod 0644 "$STAGE/$f"
done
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
