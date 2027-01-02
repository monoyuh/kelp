#!/usr/bin/env bash
# libcups — CUPS client library only. Kelp has no printing stack/daemon; only
# the shared libcups library, its headers and cups.pc are built (the pieces
# GTK3 print backends and VSCodium/Electron link against). TLS uses the
# packaged OpenSSL; PAM, D-Bus, GSSAPI, ACLs, libusb and DNS-SD are off.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "cups-$CUPS_VERSION-source.tar.gz" \
    "https://github.com/OpenPrinting/cups/releases/download/v$CUPS_VERSION/cups-$CUPS_VERSION-source.tar.gz"
SRC="$(extract_source "cups-$CUPS_VERSION-source.tar.gz" "cups-$CUPS_VERSION")"
cd "$SRC"

DEPS="$WORK/libcups-deps"
stage_deps_prefix "$DEPS" openssl zlib

# GCC 16 defaults to C23; build old C sources as C17.
export CFLAGS="$CFLAGS -std=gnu17"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --with-components=libcups \
    --with-tls=openssl \
    --enable-shared \
    --disable-static \
    --disable-libusb \
    --disable-acl \
    --disable-pam \
    --disable-dbus \
    --disable-gssapi \
    --with-dnssd=no \
    --with-languages=none

make -j"$JOBS"
make DESTDIR="$STAGE" install

# Keep only the client library, headers and pkg-config metadata.
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/locale" \
       "$STAGE/usr/share/cups" "$STAGE/usr/sbin" "$STAGE/etc"
rm -f "$STAGE/usr/bin/cups-config"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libcups.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libcups.so.2 usr/include/cups/cups.h \
         usr/lib/pkgconfig/cups.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libcups: missing $f" >&2; exit 1; }
done
echo "libcups: staged $CUPS_VERSION"
