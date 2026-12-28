#!/usr/bin/env bash
# libXfont2 — font handling library for the X server (FreeType + builtin
# bitmap fonts, no bzip2/xfs). Staged for the 0.6 X11 stack, not yet in
# ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXfont2-$LIBXFONT2_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXfont2-$LIBXFONT2_VERSION.tar.xz"
SRC="$(extract_source "libXfont2-$LIBXFONT2_VERSION.tar.xz" "libXfont2-$LIBXFONT2_VERSION")"
cd "$SRC"

DEPS_PKGS=(zlib xorgproto xtrans libfontenc libpng freetype fontconfig)
DEPS="$WORK/libXfont2-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-devel-docs \
    --without-bzip2 \
    --disable-fc
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libXfont2.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libXfont2.so.2 usr/include/X11/fonts/libxfont2.h usr/lib/pkgconfig/xfont2.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXfont2: missing $f" >&2; exit 1; }
done
echo "libXfont2: staged $LIBXFONT2_VERSION"
