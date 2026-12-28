#!/usr/bin/env bash
# libX11 — xlib client library and libx11-xcb bridge. Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libX11-1.8.14.tar.xz" \
    "https://www.x.org/releases/individual/lib/libX11-1.8.14.tar.xz"
SRC="$(extract_source "libX11-1.8.14.tar.xz" "libX11-1.8.14")"
cd "$SRC"

stage_deps_prefix "$WORK/libX11-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-specs \
    --without-lint
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libX11.so.6 usr/lib/libX11-xcb.so.1 usr/include/X11/Xlib.h usr/lib/pkgconfig/x11.pc usr/lib/pkgconfig/x11-xcb.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libX11: missing $f" >&2; exit 1; }
done
echo "libX11: staged $LIBX11_VERSION"
