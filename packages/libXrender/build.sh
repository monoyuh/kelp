#!/usr/bin/env bash
# libXrender — x rendering extension client library. Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXrender-0.9.13.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXrender-0.9.13.tar.xz"
SRC="$(extract_source "libXrender-0.9.13.tar.xz" "libXrender-0.9.13")"
cd "$SRC"

stage_deps_prefix "$WORK/libXrender-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext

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
for f in usr/lib/libXrender.so.1 usr/include/X11/extensions/Xrender.h usr/lib/pkgconfig/xrender.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXrender: missing $f" >&2; exit 1; }
done
echo "libXrender: staged $LIBXRENDER_VERSION"
