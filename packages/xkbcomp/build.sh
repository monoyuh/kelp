#!/usr/bin/env bash
# xkbcomp — XKB keymap compiler (xkbcomp). Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xkbcomp-1.5.0.tar.xz" \
    "https://www.x.org/releases/individual/app/xkbcomp-1.5.0.tar.xz"
SRC="$(extract_source "xkbcomp-1.5.0.tar.xz" "xkbcomp-1.5.0")"
cd "$SRC"

stage_deps_prefix "$WORK/xkbcomp-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM libXpm libXft libfontenc harfbuzz imlib2 libXt libXmu libxkbfile

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-specs \
    --with-xkb-config-root=/usr/share/X11/xkb
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/bin/xkbcomp; do
    [ -e "$STAGE/$f" ] || { echo "xkbcomp: missing $f" >&2; exit 1; }
    [ -L "$STAGE/$f" ] || "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/$f"
done
echo "xkbcomp: staged $XKBCOMP_VERSION"
