#!/usr/bin/env bash
# libXpm — xpm pixmap image format library. Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXpm-3.5.20.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXpm-3.5.20.tar.xz"
SRC="$(extract_source "libXpm-3.5.20.tar.xz" "libXpm-3.5.20")"
cd "$SRC"

stage_deps_prefix "$WORK/libXpm-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM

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
for f in usr/lib/libXpm.so.4 usr/include/X11/xpm.h usr/lib/pkgconfig/xpm.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXpm: missing $f" >&2; exit 1; }
done
echo "libXpm: staged $LIBXPM_VERSION"
