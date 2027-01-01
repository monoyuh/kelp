#!/usr/bin/env bash
# startup-notification — X11 startup notification library used by rofi.
# Built against the staged X11/XCB stack with static libraries and docs
# disabled. Cross-compiling skips the upstream realloc(NULL, ...) runtime
# probe via the cached lf_cv_sane_realloc value.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "startup-notification-$STARTUP_NOTIFICATION_VERSION.tar.gz" \
    "https://www.freedesktop.org/software/startup-notification/releases/startup-notification-$STARTUP_NOTIFICATION_VERSION.tar.gz"
SRC="$(extract_source "startup-notification-$STARTUP_NOTIFICATION_VERSION.tar.gz" "startup-notification-$STARTUP_NOTIFICATION_VERSION")"
cd "$SRC"

DEPS="$WORK/startup-notification-deps"
stage_deps_prefix "$DEPS" xorgproto libXau libXdmcp xcb-proto libxcb \
    xcb-util libX11

lf_cv_sane_realloc=yes ./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --x-includes="$DEPS/usr/include" \
    --x-libraries="$DEPS/usr/lib"
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libstartup-notification-1.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libstartup-notification-1.so \
         usr/include/startup-notification-1.0/libsn/sn.h \
         usr/include/startup-notification-1.0/libsn/sn-launcher.h \
         usr/lib/pkgconfig/libstartup-notification-1.0.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "startup-notification: missing $f" >&2; exit 1; }
done
echo "startup-notification: staged $STARTUP_NOTIFICATION_VERSION"
