#!/usr/bin/env bash
# libXcursor — x cursor library. Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXcursor-1.2.3.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXcursor-1.2.3.tar.xz"
SRC="$(extract_source "libXcursor-1.2.3.tar.xz" "libXcursor-1.2.3")"
cd "$SRC"

stage_deps_prefix "$WORK/libXcursor-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-specs
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libXcursor.so.1 usr/include/X11/Xcursor/Xcursor.h usr/lib/pkgconfig/xcursor.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXcursor: missing $f" >&2; exit 1; }
done
echo "libXcursor: staged $LIBXCURSOR_VERSION"
