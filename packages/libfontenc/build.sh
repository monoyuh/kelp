#!/usr/bin/env bash
# libfontenc — x font encoding library (xorg font support). Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libfontenc-1.1.10.tar.xz" \
    "https://www.x.org/releases/individual/lib/libfontenc-1.1.10.tar.xz"
SRC="$(extract_source "libfontenc-1.1.10.tar.xz" "libfontenc-1.1.10")"
cd "$SRC"

stage_deps_prefix "$WORK/libfontenc-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM libXpm libXft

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
for f in usr/lib/libfontenc.so.1 usr/include/X11/fonts/fontenc.h usr/lib/pkgconfig/fontenc.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libfontenc: missing $f" >&2; exit 1; }
done
echo "libfontenc: staged $LIBFONTENC_VERSION"
