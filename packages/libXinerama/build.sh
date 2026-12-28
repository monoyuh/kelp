#!/usr/bin/env bash
# libXinerama — xinerama multi-monitor client library. Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXinerama-1.1.6.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXinerama-1.1.6.tar.xz"
SRC="$(extract_source "libXinerama-1.1.6.tar.xz" "libXinerama-1.1.6")"
cd "$SRC"

stage_deps_prefix "$WORK/libXinerama-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr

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
for f in usr/lib/libXinerama.so.1 usr/include/X11/extensions/Xinerama.h usr/lib/pkgconfig/xinerama.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXinerama: missing $f" >&2; exit 1; }
done
echo "libXinerama: staged $LIBXINERAMA_VERSION"
