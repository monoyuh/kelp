#!/usr/bin/env bash
# libseccomp — syscall filtering library used by Flatpak. Only the shared
# library, headers and pkg-config file are installed; Python bindings, tools,
# tests and docs are skipped.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libseccomp-$LIBSECCOMP_VERSION.tar.gz" \
    "https://github.com/seccomp/libseccomp/releases/download/v$LIBSECCOMP_VERSION/libseccomp-$LIBSECCOMP_VERSION.tar.gz"
SRC="$(extract_source "libseccomp-$LIBSECCOMP_VERSION.tar.gz" "libseccomp-$LIBSECCOMP_VERSION")"
cd "$SRC"

command -v gperf >/dev/null 2>&1 || die "libseccomp: missing build tool gperf"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-python

make -j"$JOBS" -C include
make -j"$JOBS" -C src
make -C include DESTDIR="$STAGE" install-includeHEADERS
make -C src DESTDIR="$STAGE" install-libLTLIBRARIES
make DESTDIR="$STAGE" install-pkgconfDATA

rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libseccomp.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libseccomp.so.2 usr/include/seccomp.h \
         usr/include/seccomp-syscalls.h usr/lib/pkgconfig/libseccomp.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libseccomp: missing $f" >&2; exit 1; }
done
echo "libseccomp: staged $LIBSECCOMP_VERSION"
