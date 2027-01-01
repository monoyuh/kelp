#!/usr/bin/env bash
# xcb-util-keysyms — XCB keysym helper library used by rofi's X11 backend.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xcb-util-keysyms-$XCB_UTIL_KEYSYMS_VERSION.tar.xz" \
    "https://xcb.freedesktop.org/dist/xcb-util-keysyms-$XCB_UTIL_KEYSYMS_VERSION.tar.xz"
SRC="$(extract_source "xcb-util-keysyms-$XCB_UTIL_KEYSYMS_VERSION.tar.xz" "xcb-util-keysyms-$XCB_UTIL_KEYSYMS_VERSION")"
cd "$SRC"

DEPS="$WORK/xcb-util-keysyms-deps"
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
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxcb-keysyms.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxcb-keysyms.so usr/include/xcb/xcb_keysyms.h \
         usr/lib/pkgconfig/xcb-keysyms.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "xcb-util-keysyms: missing $f" >&2; exit 1; }
done
echo "xcb-util-keysyms: staged $XCB_UTIL_KEYSYMS_VERSION"
