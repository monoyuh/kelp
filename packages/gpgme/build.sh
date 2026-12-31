#!/usr/bin/env bash
# gpgme — GnuPG Made Easy library used by libostree and Flatpak. Only the
# shared C library, generated gpgme.h and pkg-config files are installed;
# the C++/JS/CL bindings, docs, tools and tests are not built/installed.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "gpgme-$GPGME_VERSION.tar.bz2" \
    "https://gnupg.org/ftp/gcrypt/gpgme/gpgme-$GPGME_VERSION.tar.bz2"
SRC="$(extract_source "gpgme-$GPGME_VERSION.tar.bz2" "gpgme-$GPGME_VERSION")"
cd "$SRC"

DEPS="$WORK/gpgme-deps"
stage_deps_prefix "$DEPS" libgpg-error libassuan
export PATH="$DEPS/usr/bin:$PATH"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --enable-languages=no \
    --disable-gpgconf-test \
    --disable-gpg-test \
    --disable-gpgsm-test \
    --disable-g13-test \
    --with-libgpg-error-prefix="$DEPS/usr" \
    --with-libassuan-prefix="$DEPS/usr"

make -j"$JOBS" -C src libgpgme.la
make -C src DESTDIR="$STAGE" \
    install-libLTLIBRARIES install-nodist_includeHEADERS install-pkgconfigDATA

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libgpgme.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libgpgme.so.45 usr/include/gpgme.h \
         usr/lib/pkgconfig/gpgme.pc usr/lib/pkgconfig/gpgme-glib.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "gpgme: missing $f" >&2; exit 1; }
done
echo "gpgme: staged $GPGME_VERSION"
