#!/usr/bin/env bash
# xauth — X authority file utility (xauth). Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xauth-1.1.5.tar.xz" \
    "https://www.x.org/releases/individual/app/xauth-1.1.5.tar.xz"
SRC="$(extract_source "xauth-1.1.5.tar.xz" "xauth-1.1.5")"
cd "$SRC"

stage_deps_prefix "$WORK/xauth-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM libXpm libXft libfontenc harfbuzz imlib2 libXt libXmu libXmu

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
for f in usr/bin/xauth; do
    [ -e "$STAGE/$f" ] || { echo "xauth: missing $f" >&2; exit 1; }
    [ -L "$STAGE/$f" ] || "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/$f"
done
echo "xauth: staged $XAUTH_VERSION"
