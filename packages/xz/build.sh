#!/usr/bin/env bash
# xz — liblzma only. The xz/lzma command-line tools, scripts, NLS and docs
# are not shipped; libarchive and libostree consume liblzma and its headers.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xz-$XZ_VERSION.tar.xz" \
    "https://github.com/tukaani-project/xz/releases/download/v$XZ_VERSION/xz-$XZ_VERSION.tar.xz"
SRC="$(extract_source "xz-$XZ_VERSION.tar.xz" "xz-$XZ_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-nls \
    --disable-xz \
    --disable-xzdec \
    --disable-lzmadec \
    --disable-lzmainfo \
    --disable-scripts \
    --disable-doc

make -j"$JOBS" -C src/liblzma
make -C src/liblzma DESTDIR="$STAGE" \
    install-libLTLIBRARIES install-pkgconfigDATA
make -C src/liblzma/api DESTDIR="$STAGE" install-nobase_includeHEADERS

rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'liblzma.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/liblzma.so.5 usr/include/lzma.h usr/include/lzma/base.h \
         usr/lib/pkgconfig/liblzma.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "xz: missing $f" >&2; exit 1; }
done
echo "xz: staged $XZ_VERSION"
