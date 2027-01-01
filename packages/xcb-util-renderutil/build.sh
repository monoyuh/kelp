#!/usr/bin/env bash
# xcb-util-renderutil — XCB RENDER extension helpers used by xcb-util-cursor
# and rofi.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xcb-util-renderutil-$XCB_UTIL_RENDERUTIL_VERSION.tar.xz" \
    "https://xcb.freedesktop.org/dist/xcb-util-renderutil-$XCB_UTIL_RENDERUTIL_VERSION.tar.xz"
SRC="$(extract_source "xcb-util-renderutil-$XCB_UTIL_RENDERUTIL_VERSION.tar.xz" "xcb-util-renderutil-$XCB_UTIL_RENDERUTIL_VERSION")"
cd "$SRC"

DEPS="$WORK/xcb-util-renderutil-deps"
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
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxcb-render-util.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxcb-render-util.so usr/include/xcb/xcb_renderutil.h \
         usr/lib/pkgconfig/xcb-renderutil.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "xcb-util-renderutil: missing $f" >&2; exit 1; }
done
echo "xcb-util-renderutil: staged $XCB_UTIL_RENDERUTIL_VERSION"
