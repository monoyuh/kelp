#!/usr/bin/env bash
# xcb-util-wm — EWMH and ICCCM window-manager helpers for rofi. The EWMH
# sources are generated from m4 templates at build time.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xcb-util-wm-$XCB_UTIL_WM_VERSION.tar.xz" \
    "https://xcb.freedesktop.org/dist/xcb-util-wm-$XCB_UTIL_WM_VERSION.tar.xz"
SRC="$(extract_source "xcb-util-wm-$XCB_UTIL_WM_VERSION.tar.xz" "xcb-util-wm-$XCB_UTIL_WM_VERSION")"
cd "$SRC"

for tool in m4; do
    command -v "$tool" >/dev/null 2>&1 || die "xcb-util-wm: missing build tool $tool"
done
DEPS="$WORK/xcb-util-wm-deps"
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
find "$STAGE/usr/lib" -maxdepth 1 -type f \
    \( -name 'libxcb-ewmh.so.*' -o -name 'libxcb-icccm.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxcb-ewmh.so usr/lib/libxcb-icccm.so \
         usr/include/xcb/xcb_ewmh.h usr/include/xcb/xcb_icccm.h \
         usr/lib/pkgconfig/xcb-ewmh.pc usr/lib/pkgconfig/xcb-icccm.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "xcb-util-wm: missing $f" >&2; exit 1; }
done
echo "xcb-util-wm: staged $XCB_UTIL_WM_VERSION"
