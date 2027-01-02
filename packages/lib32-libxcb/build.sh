#!/usr/bin/env bash
# lib32-libxcb — 32-bit X protocol C bindings for 32-bit Vulkan WSI/X11.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "libxcb-$LIBXCB_VERSION.tar.xz" \
    "https://xcb.freedesktop.org/dist/libxcb-$LIBXCB_VERSION.tar.xz"
SRC="$(extract_source "libxcb-$LIBXCB_VERSION.tar.xz" "libxcb-$LIBXCB_VERSION")"
cd "$SRC"

stage_deps32 "$WORK/lib32-libxcb-deps" xorgproto xcb-proto lib32-libXau lib32-libXdmcp

./configure \
    --host="$TARGET32" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir="$LIBDIR32" \
    --disable-static \
    --disable-devel-docs
make -j"$JOBS"
make DESTDIR="$STAGE" install
rm -f "$STAGE$LIBDIR32"/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE$LIBDIR32" -maxdepth 1 -type f -name 'libxcb*.so.*' \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libxcb.so.1 usr/lib32/libxcb-shm.so.0 usr/lib32/libxcb-xkb.so.1 \
         usr/include/xcb/xcb.h usr/lib32/pkgconfig/xcb.pc \
         usr/lib32/pkgconfig/xcb-shm.pc usr/lib32/pkgconfig/xcb-xkb.pc \
         usr/lib32/pkgconfig/xcb-glx.pc usr/lib32/pkgconfig/xcb-dri3.pc \
         usr/lib32/pkgconfig/xcb-present.pc usr/lib32/pkgconfig/xcb-sync.pc \
         usr/lib32/pkgconfig/xcb-xfixes.pc usr/lib32/pkgconfig/xcb-randr.pc \
         usr/lib32/pkgconfig/xcb-render.pc usr/lib32/pkgconfig/xcb-xinerama.pc \
         usr/include/xcb/render.h usr/include/xcb/xinerama.h; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-libxcb: missing $f" >&2; exit 1; }
done
echo "lib32-libxcb: staged $LIBXCB_VERSION"
