#!/usr/bin/env bash
# libXft — x freetype font rendering client library. Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXft-2.3.9.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXft-2.3.9.tar.xz"
SRC="$(extract_source "libXft-2.3.9.tar.xz" "libXft-2.3.9")"
cd "$SRC"

stage_deps_prefix "$WORK/libXft-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM libXpm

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
for f in usr/lib/libXft.so.2 usr/include/X11/Xft/Xft.h usr/lib/pkgconfig/xft.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXft: missing $f" >&2; exit 1; }
done
echo "libXft: staged $LIBXFT_VERSION"
