#!/usr/bin/env bash
# libXfixes — x fixes extension client library. Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXfixes-6.0.2.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXfixes-6.0.2.tar.xz"
SRC="$(extract_source "libXfixes-6.0.2.tar.xz" "libXfixes-6.0.2")"
cd "$SRC"

stage_deps_prefix "$WORK/libXfixes-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender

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
for f in usr/lib/libXfixes.so.3 usr/include/X11/extensions/Xfixes.h usr/lib/pkgconfig/xfixes.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXfixes: missing $f" >&2; exit 1; }
done
echo "libXfixes: staged $LIBXFIXES_VERSION"
