#!/usr/bin/env bash
# libXi — x input extension client library (xinput2). Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXi-1.8.4.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXi-1.8.4.tar.xz"
SRC="$(extract_source "libXi-1.8.4.tar.xz" "libXi-1.8.4")"
cd "$SRC"

stage_deps_prefix "$WORK/libXi-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage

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
for f in usr/lib/libXi.so.6 usr/include/X11/extensions/XInput2.h usr/lib/pkgconfig/xi.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXi: missing $f" >&2; exit 1; }
done
echo "libXi: staged $LIBXI_VERSION"
