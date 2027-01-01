#!/usr/bin/env bash
# busybox — the single-binary userland (/bin, /sbin, /usr/bin, /usr/sbin)
# cross-compiled with glibc and the Haswell-level baseline.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "busybox-$BUSYBOX_VERSION.tar.bz2" \
    "https://busybox.net/downloads/busybox-$BUSYBOX_VERSION.tar.bz2"
SRC="$(extract_source "busybox-$BUSYBOX_VERSION.tar.bz2" "busybox-$BUSYBOX_VERSION")"
cd "$SRC"

make ARCH=x86_64 CROSS_COMPILE="$TARGET-" defconfig >/dev/null

# Stay dynamically linked against glibc (smaller, one libc on the system) and
# enable the interactive shell niceties a daily driver needs.
set_opt() {
    local key="$1" value="$2"
    if grep -q "^$key=" .config || grep -q "^# $key is not set" .config; then
        if [ "$value" = "n" ]; then
            sed -i "s/^$key=.*/# $key is not set/; s/^# $key is not set/# $key is not set/" .config
        else
            sed -i "s/^$key=.*/$key=$value/; s/^# $key is not set/$key=$value/" .config
        fi
    fi
}
set_opt CONFIG_STATIC n
set_opt CONFIG_FEATURE_EDITING y
set_opt CONFIG_FEATURE_TAB_COMPLETION y
set_opt CONFIG_FEATURE_EDITING_HISTORY 256
set_opt CONFIG_ASH y
set_opt CONFIG_ASH_INTERNAL_GLOB y
set_opt CONFIG_FEATURE_SH_STANDALONE n
set_opt CONFIG_FEATURE_PREFER_APPLETS y
set_opt CONFIG_FEATURE_EDITING_SAVE_ON_EXIT y
# Runtime module loading (AMDGPU, HDA/USB audio) and the X11 VT/session
# helpers must always be present in the single-binary userland.
set_opt CONFIG_MODPROBE y
set_opt CONFIG_SETSID y
set_opt CONFIG_TTY y
# Store account passwords with SHA-512 crypt (mtree-style $6$) by default.
set_opt CONFIG_FEATURE_DEFAULT_PASSWD_ALGO '"sha512"'
set_opt CONFIG_TC n
set_opt CONFIG_FEATURE_TC_INGRESS n
yes "" | make ARCH=x86_64 CROSS_COMPILE="$TARGET-" oldconfig >/dev/null || true

make -j"$JOBS" ARCH=x86_64 CROSS_COMPILE="$TARGET-" HOSTCC=gcc EXTRA_CFLAGS="$CFLAGS"
make ARCH=x86_64 CROSS_COMPILE="$TARGET-" CONFIG_PREFIX="$STAGE" install >/dev/null

# /sbin/init belongs to kelp-init (the Rust PID 1), not to busybox's
# init applet. Removing the applet link here keeps package file ownership
# unambiguous. /linuxrc is a legacy busybox init fallback we do not use.
rm -f "$STAGE/sbin/init" "$STAGE/linuxrc"

# The applet symlinks are created relative to their directories; /bin/busybox
# is the single real binary.
[ -x "$STAGE/bin/busybox" ] && [ -L "$STAGE/bin/sh" ] || {
    echo "busybox: unexpected install layout" >&2
    find "$STAGE" -maxdepth 2 | head -20 >&2
    exit 1
}
# The no-udev boot path, zram/perf helpers and X11 session wrappers depend on
# these applets; a defconfig mismatch must fail the package build instead of
# producing an ISO that cannot load amdgpu, configure swap or run the tuning
# and engineering scripts.
for applet in modprobe setsid tty \
              mkswap swapon swapoff \
              awk grep head tail sed dd nproc cat uname; do
    [ -n "$(find "$STAGE" -type l -name "$applet" -print -quit)" ] || {
        echo "busybox: required applet '$applet' is missing (check .config)" >&2
        exit 1
    }
done
echo "busybox: staged $(find "$STAGE" -type l | wc -l) applets"
