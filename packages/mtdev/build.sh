#!/usr/bin/env bash
# mtdev — multitouch protocol translation library required by the evdev
# X input driver. Staged for the 0.6 X11 stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "mtdev-$MTDEV_VERSION.tar.bz2" \
    "https://bitmath.org/code/mtdev/mtdev-$MTDEV_VERSION.tar.bz2"
SRC="$(extract_source "mtdev-$MTDEV_VERSION.tar.bz2" "mtdev-$MTDEV_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libmtdev.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libmtdev.so.1 usr/include/mtdev.h usr/lib/pkgconfig/mtdev.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "mtdev: missing $f" >&2; exit 1; }
done
echo "mtdev: staged $MTDEV_VERSION"
