#!/usr/bin/env bash
# curl — shared libcurl with OpenSSL and zlib only. The curl CLI, manual,
# docs and optional protocol backends are not built; libostree and Flatpak
# consume the library and headers.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "curl-$CURL_VERSION.tar.xz" \
    "https://curl.se/download/curl-$CURL_VERSION.tar.xz"
SRC="$(extract_source "curl-$CURL_VERSION.tar.xz" "curl-$CURL_VERSION")"
cd "$SRC"

DEPS="$WORK/curl-deps"
stage_deps_prefix "$DEPS" zlib openssl

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --enable-shared \
    --disable-static \
    --disable-docs \
    --disable-manual \
    --disable-ipfs \
    --disable-ldap \
    --disable-ldaps \
    --disable-ftp \
    --disable-telnet \
    --disable-tftp \
    --disable-rtsp \
    --disable-dict \
    --disable-gopher \
    --disable-imap \
    --disable-pop3 \
    --disable-smtp \
    --disable-mqtt \
    --disable-websockets \
    --with-openssl="$DEPS/usr" \
    --with-zlib="$DEPS/usr" \
    --with-ca-bundle=/etc/ssl/certs/ca-certificates.crt \
    --without-ca-path \
    --without-libidn2 \
    --without-nghttp2 \
    --without-ngtcp2 \
    --without-nghttp3 \
    --without-quiche \
    --without-libuv \
    --without-zstd \
    --without-brotli \
    --without-libpsl \
    --without-libssh2 \
    --without-libssh \
    --without-gssapi \
    --without-libgsasl

make -j"$JOBS" -C lib
make -C lib DESTDIR="$STAGE" install-libLTLIBRARIES
make -C include/curl DESTDIR="$STAGE" install-pkgincludeHEADERS
make DESTDIR="$STAGE" install-pkgconfigDATA

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libcurl.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libcurl.so.4 usr/include/curl/curl.h \
         usr/include/curl/curlver.h usr/lib/pkgconfig/libcurl.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "curl: missing $f" >&2; exit 1; }
done
echo "curl: staged $CURL_VERSION"
