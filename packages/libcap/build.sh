#!/usr/bin/env bash
# libcap — shared libcap and sys/capability.h needed by bubblewrap and
# flatpak. Only the libcap directory is built and installed; libpsx, PAM,
# Go, tests and the setcap/getcap tools are not part of this package.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libcap-$LIBCAP_VERSION.tar.xz" \
    "https://www.kernel.org/pub/linux/libs/security/linux-privs/libcap2/libcap-$LIBCAP_VERSION.tar.xz"
SRC="$(extract_source "libcap-$LIBCAP_VERSION.tar.xz" "libcap-$LIBCAP_VERSION")"

command -v gperf >/dev/null 2>&1 || die "libcap: missing build tool gperf"
DEPS="$WORK/libcap-deps"
rm -rf "$DEPS"; mkdir -p "$DEPS"

make -C "$SRC/libcap" -j"$JOBS" \
    CROSS_COMPILE="$TARGET-" \
    BUILD_CC=gcc \
    BUILD_CFLAGS=-O2 \
    USE_GPERF=yes \
    PTHREADS=no \
    SHARED=yes \
    prefix=/usr \
    lib=lib
make -C "$SRC/libcap" \
    FAKEROOT="$STAGE" \
    CROSS_COMPILE="$TARGET-" \
    BUILD_CC=gcc \
    DEPRECATED=no \
    USE_GPERF=yes \
    PTHREADS=no \
    SHARED=yes \
    prefix=/usr \
    lib=lib \
    install-shared-cap

rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libcap.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libcap.so.2 usr/include/sys/capability.h libcap.pc; do
    if [ "$f" = libcap.pc ]; then
        path=usr/lib/pkgconfig/libcap.pc
    else
        path=$f
    fi
    [ -e "$STAGE/$path" ] || [ -L "$STAGE/$path" ] \
        || { echo "libcap: missing $path" >&2; exit 1; }
done
echo "libcap: staged $LIBCAP_VERSION"
