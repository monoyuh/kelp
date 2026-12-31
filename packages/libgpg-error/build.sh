#!/usr/bin/env bash
# libgpg-error — error code library and gpgrt-config helper used by libassuan,
# gpgme, libostree and Flatpak. Only the shared library, generated headers,
# pkg-config file and gpgrt-config are installed; documentation, tests, NLS
# and non-C language bindings are disabled, and the gpg-error binary is built
# only as part of the src directory's normal dependencies but not installed.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libgpg-error-$LIBGPG_ERROR_VERSION.tar.bz2" \
    "https://gnupg.org/ftp/gcrypt/libgpg-error/libgpg-error-$LIBGPG_ERROR_VERSION.tar.bz2"
SRC="$(extract_source "libgpg-error-$LIBGPG_ERROR_VERSION.tar.bz2" "libgpg-error-$LIBGPG_ERROR_VERSION")"
cd "$SRC"

OBJDUMP="$TARGET-objdump" ./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-nls \
    --disable-languages \
    --disable-doc \
    --disable-tests

make -j"$JOBS" -C src
make -C src DESTDIR="$STAGE" \
    install-libLTLIBRARIES install-nodist_includeHEADERS \
    install-pkgconfigDATA install-binSCRIPTS

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libgpg-error.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libgpg-error.so.0 usr/include/gpg-error.h \
         usr/include/gpgrt.h usr/lib/pkgconfig/gpg-error.pc \
         usr/bin/gpgrt-config; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libgpg-error: missing $f" >&2; exit 1; }
done
echo "libgpg-error: staged $LIBGPG_ERROR_VERSION"
