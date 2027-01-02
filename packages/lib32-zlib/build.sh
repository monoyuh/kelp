#!/usr/bin/env bash
# lib32-zlib — 32-bit zlib for the multilib graphics stack.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "zlib-$ZLIB_VERSION.tar.xz" \
    "https://github.com/madler/zlib/releases/download/v$ZLIB_VERSION/zlib-$ZLIB_VERSION.tar.xz"
SRC="$(extract_source "zlib-$ZLIB_VERSION.tar.xz" "zlib-$ZLIB_VERSION")"
cd "$SRC"

CC="$TARGET32-gcc" \
AR="$TARGET32-ar" \
RANLIB="$TARGET32-ranlib" \
./configure \
    --prefix=/usr \
    --libdir="$LIBDIR32" \
    --shared
make -j"$JOBS"
make DESTDIR="$STAGE" install
rm -rf "$STAGE/usr/share/man" "$STAGE/usr/share/doc"
find "$STAGE$LIBDIR32" -maxdepth 1 -type f -name 'libz.so.*' \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in "usr/lib32/libz.so.1" "usr/include/zlib.h" "usr/lib32/pkgconfig/zlib.pc"; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-zlib: missing $f" >&2; exit 1; }
done
echo "lib32-zlib: staged $ZLIB_VERSION"
