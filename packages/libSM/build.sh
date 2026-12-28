#!/usr/bin/env bash
# libSM — x session management client library. Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libSM-1.2.6.tar.xz" \
    "https://www.x.org/releases/individual/lib/libSM-1.2.6.tar.xz"
SRC="$(extract_source "libSM-1.2.6.tar.xz" "libSM-1.2.6")"
cd "$SRC"

stage_deps_prefix "$WORK/libSM-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi libICE

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-specs \
    --without-libuuid
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libSM.so.6 usr/include/X11/SM/SM.h usr/lib/pkgconfig/sm.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libSM: missing $f" >&2; exit 1; }
done
echo "libSM: staged $LIBSM_VERSION"
