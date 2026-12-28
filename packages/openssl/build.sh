#!/usr/bin/env bash
# openssl — TLS/crypto library and command-line toolkit. Required for
# wpa_supplicant's WPA3/SAE and WPA-Enterprise (EAP-TLS) support, and the
# foundation for curl, git and OpenSSH later on.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "openssl-$OPENSSL_VERSION.tar.gz" \
    "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz"
SRC="$(extract_source "openssl-$OPENSSL_VERSION.tar.gz" "openssl-$OPENSSL_VERSION")"
cd "$SRC"

# OpenSSL's own Configure drives the cross build through --cross-compile-prefix
# (it needs target ar/ranlib/ranlib-like tools and never runs target binaries).
# We ship shared libraries, headers and apps; static archives and man pages
# only bloat a binary-repository distro.
./Configure \
    linux-x86_64 \
    --cross-compile-prefix="$TARGET-" \
    --prefix=/usr \
    --libdir=lib \
    --openssldir=/etc/ssl \
    shared no-docs no-tests
make -j"$JOBS"
make DESTDIR="$STAGE" install_sw install_ssldirs

rm -f "$STAGE/usr/lib/libcrypto.a" "$STAGE/usr/lib/libssl.a"
find "$STAGE/usr/lib" -type f \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/openssl"
for f in usr/bin/openssl usr/lib/libcrypto.so.3 usr/lib/libssl.so.3 \
         usr/lib/pkgconfig/openssl.pc usr/include/openssl/ssl.h etc/ssl/openssl.cnf; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] || { echo "openssl: missing $f" >&2; exit 1; }
done
echo "openssl: staged $OPENSSL_VERSION"
