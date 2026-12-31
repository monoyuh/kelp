#!/usr/bin/env bash
# libassuan — IPC library used by gpgme. Only the shared library, generated
# assuan.h header and pkg-config file are installed; docs/tests are skipped
# and the libassuan-config wrapper is not shipped.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libassuan-$LIBASSUAN_VERSION.tar.bz2" \
    "https://gnupg.org/ftp/gcrypt/libassuan/libassuan-$LIBASSUAN_VERSION.tar.bz2"
SRC="$(extract_source "libassuan-$LIBASSUAN_VERSION.tar.bz2" "libassuan-$LIBASSUAN_VERSION")"
cd "$SRC"

DEPS="$WORK/libassuan-deps"
stage_deps_prefix "$DEPS" libgpg-error
export PATH="$DEPS/usr/bin:$PATH"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-doc \
    --with-libgpg-error-prefix="$DEPS/usr"

make -j"$JOBS" -C src
make -C src DESTDIR="$STAGE" \
    install-libLTLIBRARIES install-nodist_includeHEADERS install-pkgconfigDATA

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libassuan.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libassuan.so.9 usr/include/assuan.h \
         usr/lib/pkgconfig/libassuan.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libassuan: missing $f" >&2; exit 1; }
done
echo "libassuan: staged $LIBASSUAN_VERSION"
