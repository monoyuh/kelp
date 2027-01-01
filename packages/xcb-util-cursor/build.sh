#!/usr/bin/env bash
# xcb-util-cursor — XCB cursor library used by rofi's X11 backend. The
# shape_to_id.c table is shipped pre-generated; host gperf is required if
# make decides to regenerate it.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xcb-util-cursor-$XCB_UTIL_CURSOR_VERSION.tar.xz" \
    "https://xcb.freedesktop.org/dist/xcb-util-cursor-$XCB_UTIL_CURSOR_VERSION.tar.xz"
SRC="$(extract_source "xcb-util-cursor-$XCB_UTIL_CURSOR_VERSION.tar.xz" "xcb-util-cursor-$XCB_UTIL_CURSOR_VERSION")"
cd "$SRC"

for tool in gperf; do
    command -v "$tool" >/dev/null 2>&1 || die "xcb-util-cursor: missing build tool $tool"
done
DEPS="$WORK/xcb-util-cursor-deps"
stage_deps_prefix "$DEPS" xorgproto libXau libXdmcp xcb-proto libxcb \
    xcb-util xcb-util-renderutil xcb-util-image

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
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxcb-cursor.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxcb-cursor.so usr/include/xcb/xcb_cursor.h \
         usr/lib/pkgconfig/xcb-cursor.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "xcb-util-cursor: missing $f" >&2; exit 1; }
done
echo "xcb-util-cursor: staged $XCB_UTIL_CURSOR_VERSION"
