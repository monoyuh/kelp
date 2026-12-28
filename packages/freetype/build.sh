#!/usr/bin/env bash
# freetype — font rasterizer used by fontconfig, libXft and underterm.
# Built with zlib + libpng only (no brotli/bzip2/harfbuzz yet); staged for
# the 0.6 X11 stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "freetype-$FREETYPE_VERSION.tar.xz" \
    "https://download.savannah.gnu.org/releases/freetype/freetype-$FREETYPE_VERSION.tar.xz"
SRC="$(extract_source "freetype-$FREETYPE_VERSION.tar.xz" "freetype-$FREETYPE_VERSION")"
cd "$SRC"

for dep in zlib libpng; do
    [ -d "$WORK/stage/$dep/usr" ] \
        || die "freetype: $WORK/stage/$dep missing (build $dep first)"
done
DEPS="$WORK/freetype-deps"
rm -rf "$DEPS"
mkdir -p "$DEPS"
for dep in zlib libpng; do cp -a "$WORK/stage/$dep/." "$DEPS/"; done

export PKG_CONFIG_LIBDIR="$DEPS/usr/lib/pkgconfig:$DEPS/usr/share/pkgconfig"
export PKG_CONFIG_PATH=""
export PKG_CONFIG_SYSROOT_DIR="$DEPS"
export CPPFLAGS="${CPPFLAGS:-} -I$DEPS/usr/include"
export LDFLAGS="${LDFLAGS:-} -L$DEPS/usr/lib -Wl,-rpath-link,$DEPS/usr/lib"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --with-zlib=yes \
    --with-png=yes \
    --with-bzip2=no \
    --with-brotli=no \
    --with-harfbuzz=no \
    --with-librsvg=no
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libfreetype.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libfreetype.so.6 usr/include/freetype2/ft2build.h usr/lib/pkgconfig/freetype2.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "freetype: missing $f" >&2; exit 1; }
done
echo "freetype: staged $FREETYPE_VERSION"
