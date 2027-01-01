#!/usr/bin/env bash
# xcb-util — XCB convenience/core helper library and atom/aux/event
# pkg-config metadata. Opt-in desktop launcher dependency (rofi and
# startup-notification).
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xcb-util-$XCB_UTIL_VERSION.tar.xz" \
    "https://xcb.freedesktop.org/dist/xcb-util-$XCB_UTIL_VERSION.tar.xz"
SRC="$(extract_source "xcb-util-$XCB_UTIL_VERSION.tar.xz" "xcb-util-$XCB_UTIL_VERSION")"
cd "$SRC"

DEPS="$WORK/xcb-util-deps"
stage_deps_prefix "$DEPS" xorgproto libXau libXdmcp xcb-proto libxcb

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-devel-docs
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxcb-util.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxcb-util.so usr/include/xcb/xcb_util.h \
         usr/include/xcb/xcb_atom.h usr/include/xcb/xcb_aux.h \
         usr/include/xcb/xcb_event.h usr/lib/pkgconfig/xcb-util.pc \
         usr/lib/pkgconfig/xcb-atom.pc usr/lib/pkgconfig/xcb-aux.pc \
         usr/lib/pkgconfig/xcb-event.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "xcb-util: missing $f" >&2; exit 1; }
done
echo "xcb-util: staged $XCB_UTIL_VERSION"
