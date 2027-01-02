#!/usr/bin/env bash
# lib32-libX11 — 32-bit Xlib client library and X11-xcb bridge for 32-bit
# Vulkan WSI and games.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "libX11-$LIBX11_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libX11-$LIBX11_VERSION.tar.xz"
SRC="$(extract_source "libX11-$LIBX11_VERSION.tar.xz" "libX11-$LIBX11_VERSION")"
cd "$SRC"

stage_deps32 "$WORK/lib32-libX11-deps" xorgproto xtrans xcb-proto \
    lib32-libXau lib32-libXdmcp lib32-libxcb

./configure \
    --host="$TARGET32" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir="$LIBDIR32" \
    --disable-static \
    --disable-specs \
    --without-lint
make -j"$JOBS"
make DESTDIR="$STAGE" install
rm -f "$STAGE$LIBDIR32"/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE/usr/include/X11/extensions/XKBgeom.h"
# XErrorDB, Xcms.txt and the locale/compose tables under /usr/share/X11 are
# architecture-independent and already owned by the 64-bit libX11 package.
rm -rf "$STAGE/usr/share/X11"
if find "$STAGE/usr/share" -type f -print -quit 2>/dev/null | grep -q .; then
    echo "lib32-libX11: architecture-independent data leaked into stage" >&2
    find "$STAGE/usr/share" -type f >&2 || true
    exit 1
fi
find "$STAGE$LIBDIR32" -maxdepth 1 -type f \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libX11.so.6 usr/lib32/libX11-xcb.so.1 \
         usr/include/X11/Xlib.h usr/lib32/pkgconfig/x11.pc \
         usr/lib32/pkgconfig/x11-xcb.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-libX11: missing $f" >&2; exit 1; }
done
echo "lib32-libX11: staged $LIBX11_VERSION"
