#!/usr/bin/env bash
# libarchive — archive and compression library used by libostree and
# Flatpak. Built without the bsdtar/bsdcat/bsdcpio/bsdunzip tools and
# without bzip2/lz4/LZO/libb2/xml/expat/md support; gzip, xz, zstd and
# OpenSSL hashing remain enabled.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libarchive-$LIBARCHIVE_VERSION.tar.xz" \
    "https://github.com/libarchive/libarchive/releases/download/v$LIBARCHIVE_VERSION/libarchive-$LIBARCHIVE_VERSION.tar.xz"
SRC="$(extract_source "libarchive-$LIBARCHIVE_VERSION.tar.xz" "libarchive-$LIBARCHIVE_VERSION")"
cd "$SRC"

DEPS="$WORK/libarchive-deps"
stage_deps_prefix "$DEPS" zlib openssl xz zstd

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-bsdtar \
    --disable-bsdcat \
    --disable-bsdcpio \
    --disable-bsdunzip \
    --disable-xattr \
    --disable-acl \
    --without-bz2lib \
    --without-libb2 \
    --without-lz4 \
    --without-iconv \
    --without-xml2 \
    --without-expat \
    --without-md
make -j"$JOBS" libarchive.la
make DESTDIR="$STAGE" \
    install-libLTLIBRARIES install-includeHEADERS install-pkgconfigDATA

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libarchive.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libarchive.so.13 usr/include/archive.h \
         usr/include/archive_entry.h usr/lib/pkgconfig/libarchive.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libarchive: missing $f" >&2; exit 1; }
done
echo "libarchive: staged $LIBARCHIVE_VERSION"
