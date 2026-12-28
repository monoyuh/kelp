#!/usr/bin/env bash
# libXmu — X miscellaneous utilities (libXmu and libXmuu). Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXmu-1.3.1.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXmu-1.3.1.tar.xz"
SRC="$(extract_source "libXmu-1.3.1.tar.xz" "libXmu-1.3.1")"
cd "$SRC"

stage_deps_prefix "$WORK/libXmu-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM libXpm libXft libfontenc harfbuzz imlib2 libXt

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
for f in usr/lib/libXmu.so.6 usr/lib/libXmuu.so.1 usr/include/X11/Xmu/Xmu.h usr/lib/pkgconfig/xmu.pc usr/lib/pkgconfig/xmuu.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXmu: missing $f" >&2; exit 1; }
done
echo "libXmu: staged $LIBXMU_VERSION"
