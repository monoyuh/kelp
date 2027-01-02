#!/usr/bin/env bash
# lib32-expat — 32-bit Expat XML parser for the multilib graphics stack.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "expat-$EXPAT_VERSION.tar.xz" \
    "https://github.com/libexpat/libexpat/releases/download/R_${EXPAT_VERSION//./_}/expat-$EXPAT_VERSION.tar.xz"
SRC="$(extract_source "expat-$EXPAT_VERSION.tar.xz" "expat-$EXPAT_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET32" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir="$LIBDIR32" \
    --disable-static \
    --without-docbook \
    --without-xmlwf \
    --without-examples \
    --without-tests
make -j"$JOBS"
make DESTDIR="$STAGE" install
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE$LIBDIR32"/*.la
find "$STAGE$LIBDIR32" -maxdepth 1 -type f -name 'libexpat.so.*' \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libexpat.so.1 usr/include/expat.h usr/lib32/pkgconfig/expat.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-expat: missing $f" >&2; exit 1; }
done
echo "lib32-expat: staged $EXPAT_VERSION"
