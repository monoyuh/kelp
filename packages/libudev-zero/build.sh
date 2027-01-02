#!/usr/bin/env bash
# libudev-zero — tiny libudev-compatible shim for systems without udev.
# Kelp has no udev daemon; VSCodium/Electron (and other desktop software)
# link against libudev.so.1, which this provides. Only the shared library,
# header and pkg-config metadata are installed (no static archive).
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libudev-zero-$LIBUDEV_ZERO_VERSION.tar.gz" \
    "https://github.com/illiliti/libudev-zero/archive/refs/tags/$LIBUDEV_ZERO_VERSION.tar.gz"
SRC="$(extract_source "libudev-zero-$LIBUDEV_ZERO_VERSION.tar.gz" "libudev-zero-$LIBUDEV_ZERO_VERSION")"
cd "$SRC"

make \
    CC="$TARGET-gcc" \
    AR="$TARGET-ar" \
    PREFIX=/usr \
    LIBDIR=/usr/lib \
    SHAREDIR=/usr/share \
    INCLUDEDIR=/usr/include \
    PKGCONFIGDIR=/usr/lib/pkgconfig \
    DESTDIR="$STAGE" \
    install-shared

"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/lib/libudev.so.1"
for f in usr/lib/libudev.so.1 usr/include/libudev.h usr/lib/pkgconfig/libudev.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libudev-zero: missing $f" >&2; exit 1; }
done
[ -L "$STAGE/usr/lib/libudev.so" ] \
    || { echo "libudev-zero: missing libudev.so symlink" >&2; exit 1; }
echo "libudev-zero: staged $LIBUDEV_ZERO_VERSION"
