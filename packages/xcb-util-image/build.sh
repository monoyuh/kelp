#!/usr/bin/env bash
# xcb-util-image — XCB image convenience library used by xcb-util-cursor
# and rofi. The noinst test/image helpers are compiled during the normal
# build and link against staged xcb/xcb-shm/xcb-util/xproto.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xcb-util-image-$XCB_UTIL_IMAGE_VERSION.tar.xz" \
    "https://xcb.freedesktop.org/dist/xcb-util-image-$XCB_UTIL_IMAGE_VERSION.tar.xz"
SRC="$(extract_source "xcb-util-image-$XCB_UTIL_IMAGE_VERSION.tar.xz" "xcb-util-image-$XCB_UTIL_IMAGE_VERSION")"
cd "$SRC"

DEPS="$WORK/xcb-util-image-deps"
stage_deps_prefix "$DEPS" xorgproto libXau libXdmcp xcb-proto libxcb xcb-util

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
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxcb-image.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxcb-image.so usr/include/xcb/xcb_image.h \
         usr/include/xcb/xcb_pixel.h usr/include/xcb/xcb_bitops.h \
         usr/lib/pkgconfig/xcb-image.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "xcb-util-image: missing $f" >&2; exit 1; }
done
echo "xcb-util-image: staged $XCB_UTIL_IMAGE_VERSION"
