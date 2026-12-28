#!/usr/bin/env bash
# libpng — PNG image library needed by freetype/imlib2 on the 0.6 X11 stack.
# Staged recipe; not yet in ALL_PACKAGES until the X11 chain is enabled.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libpng-$LIBPNG_VERSION.tar.xz" \
    "https://downloads.sourceforge.net/project/libpng/libpng16/$LIBPNG_VERSION/libpng-$LIBPNG_VERSION.tar.xz"
SRC="$(extract_source "libpng-$LIBPNG_VERSION.tar.xz" "libpng-$LIBPNG_VERSION")"
cd "$SRC"

ZLIB="$WORK/stage/zlib"
[ -f "$ZLIB/usr/lib/libz.so" ] || die "libpng: zlib stage missing (build zlib first)"

# Merge the staged dependency so pkg-config (via PKG_CONFIG_SYSROOT_DIR) sees
# the cross zlib.pc and never a host library.
DEPS="$WORK/libpng-deps"
rm -rf "$DEPS"
mkdir -p "$DEPS"
cp -a "$ZLIB/." "$DEPS/"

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
    --disable-tools
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/man" "$STAGE/usr/share/doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libpng*.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libpng16.so.16 usr/include/png.h usr/lib/pkgconfig/libpng16.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libpng: missing $f" >&2; exit 1; }
done
echo "libpng: staged $LIBPNG_VERSION"
