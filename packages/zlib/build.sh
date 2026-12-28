#!/usr/bin/env bash
# zlib — compression library needed by libpng/freetype/imlib2 and the X11
# stack. Shared library + headers + zlib.pc for later build stages; staged
# for the 0.6 desktop, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "zlib-$ZLIB_VERSION.tar.xz" \
    "https://github.com/madler/zlib/releases/download/v$ZLIB_VERSION/zlib-$ZLIB_VERSION.tar.xz"
SRC="$(extract_source "zlib-$ZLIB_VERSION.tar.xz" "zlib-$ZLIB_VERSION")"
cd "$SRC"

CC="$TARGET-gcc" \
AR="$TARGET-ar" \
RANLIB="$TARGET-ranlib" \
./configure \
    --prefix=/usr \
    --libdir=/usr/lib \
    --shared
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/man" "$STAGE/usr/share/doc"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libz.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libz.so.1 usr/include/zlib.h usr/lib/pkgconfig/zlib.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "zlib: missing $f" >&2; exit 1; }
done
echo "zlib: staged $ZLIB_VERSION"
