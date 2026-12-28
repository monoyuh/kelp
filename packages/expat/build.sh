#!/usr/bin/env bash
# expat — XML parser used by fontconfig and other X11/font tooling.
# Staged for the 0.6 desktop, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "expat-$EXPAT_VERSION.tar.xz" \
    "https://github.com/libexpat/libexpat/releases/download/R_${EXPAT_VERSION//./_}/expat-$EXPAT_VERSION.tar.xz"
SRC="$(extract_source "expat-$EXPAT_VERSION.tar.xz" "expat-$EXPAT_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --without-docbook \
    --without-xmlwf \
    --without-examples \
    --without-tests
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libexpat.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libexpat.so.1 usr/include/expat.h usr/lib/pkgconfig/expat.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "expat: missing $f" >&2; exit 1; }
done
echo "expat: staged $EXPAT_VERSION"
