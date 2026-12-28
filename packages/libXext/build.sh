#!/usr/bin/env bash
# libXext — x11 extension client library (xshm, xshape, ...). Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXext-1.3.7.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXext-1.3.7.tar.xz"
SRC="$(extract_source "libXext-1.3.7.tar.xz" "libXext-1.3.7")"
cd "$SRC"

stage_deps_prefix "$WORK/libXext-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11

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
for f in usr/lib/libXext.so.6 usr/include/X11/extensions/XShm.h usr/lib/pkgconfig/xext.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXext: missing $f" >&2; exit 1; }
done
echo "libXext: staged $LIBXEXT_VERSION"
