#!/usr/bin/env bash
# lib32-libxshmfence — 32-bit X shared memory fence library (DRI3).
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "libxshmfence-$LIBXSHMFENCE_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libxshmfence-$LIBXSHMFENCE_VERSION.tar.xz"
SRC="$(extract_source "libxshmfence-$LIBXSHMFENCE_VERSION.tar.xz" "libxshmfence-$LIBXSHMFENCE_VERSION")"
cd "$SRC"

stage_deps32 "$WORK/lib32-libxshmfence-deps" xorgproto

./configure \
    --host="$TARGET32" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir="$LIBDIR32" \
    --disable-static \
    --disable-specs
make -j"$JOBS"
make DESTDIR="$STAGE" install
rm -f "$STAGE$LIBDIR32"/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE$LIBDIR32" -maxdepth 1 -type f -name 'libxshmfence.so.*' \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libxshmfence.so.1 usr/include/X11/xshmfence.h \
         usr/lib32/pkgconfig/xshmfence.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-libxshmfence: missing $f" >&2; exit 1; }
done
echo "lib32-libxshmfence: staged $LIBXSHMFENCE_VERSION"
