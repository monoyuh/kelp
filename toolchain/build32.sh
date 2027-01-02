#!/usr/bin/env bash
# Kelp Linux — bootstrap the 32-bit i686-linux-gnu multilib toolchain from
# source.
#
# This is a separate sysroot/toolchain pass from toolchain/build.sh. It is used
# only to build the `lib32-*` packages (32-bit glibc, libstdc++, libdrm, X11,
# Vulkan loader, Mesa RADV/radeonsi) that 32-bit games need on x86-64.
#
# Layout:
#   build/toolchain32/bin/i686-linux-gnu-*    compiler/binutils
#   build/toolchain32/i686-linux-gnu/         build sysroot
#     lib/ld-linux.so.2, lib/libc.so.6        runtime shared objects (slibdir /lib)
#     usr/lib32/                              dev libs/crt*, installed /usr/lib32
#     usr/lib -> lib32                         build-time search-path shim
#
# glibc is configured with --libdir=/usr/lib32, so its built-in loader search
# path is /lib:/usr/lib32; the 64-bit runtime lives in /lib64 and /usr/lib.
#
# Usage: ./toolchain/build32.sh
# Env:   JOBS, BUILD_DIR (default ./build), SOURCES_DIR, CACHE_DIR,
#        TOOLCHAIN32_DIR
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/versions.env
source "$ROOT/config/versions.env"

TARGET="${TARGET32:-i686-linux-gnu}"
BUILD_ROOT="${BUILD_DIR:-$ROOT/build}"
SOURCES="${SOURCES_DIR:-$BUILD_ROOT/sources}"
CACHE="${CACHE_DIR:-$BUILD_ROOT/cache}"
PREFIX="${TOOLCHAIN32_DIR:-$BUILD_ROOT/toolchain32}"
SYSROOT="$PREFIX/$TARGET"
JOBS="${JOBS:-$(nproc)}"
STAMPS="$PREFIX/.stamps"
WORK="$CACHE/toolchain32"

log() { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

export PATH="$PREFIX/bin:$PATH"
export LC_ALL=C

mkdir -p "$SOURCES" "$PREFIX" "$STAMPS" "$WORK/src" "$WORK/build"

fetch() {
    local file="$1" url="$2"
    if [ ! -s "$SOURCES/$file" ]; then
        log "fetching $file"
        curl -fL --retry 3 --retry-delay 2 -o "$SOURCES/$file.part" "$url"
        mv "$SOURCES/$file.part" "$SOURCES/$file"
    fi
}

log "Fetching 32-bit toolchain sources"
fetch "binutils-$BINUTILS_VERSION.tar.xz" "https://ftp.gnu.org/gnu/binutils/binutils-$BINUTILS_VERSION.tar.xz"
fetch "gcc-$GCC_VERSION.tar.xz" "https://ftp.gnu.org/gnu/gcc/gcc-$GCC_VERSION/gcc-$GCC_VERSION.tar.xz"
fetch "glibc-$GLIBC_VERSION.tar.xz" "https://ftp.gnu.org/gnu/glibc/glibc-$GLIBC_VERSION.tar.xz"
fetch "linux-$LINUX_VERSION.tar.xz" "https://cdn.kernel.org/pub/linux/kernel/v${LINUX_VERSION%%.*}.x/linux-$LINUX_VERSION.tar.xz"

log "Verifying checksums"
for archive in "binutils-$BINUTILS_VERSION.tar.xz" "gcc-$GCC_VERSION.tar.xz" \
               "glibc-$GLIBC_VERSION.tar.xz" "linux-$LINUX_VERSION.tar.xz"; do
    line=$(grep -F "  $archive" "$ROOT/config/sources.sha256" || true)
    [ -n "$line" ] || die "no checksum pinned for $archive"
    echo "$line" | (cd "$SOURCES" && sha256sum -c -) || die "checksum mismatch for $archive"
done

extract() {
    local archive="$1" dirname="$2"
    if [ ! -d "$WORK/src/$dirname" ]; then
        log "extracting $archive"
        tar -xf "$SOURCES/$archive" -C "$WORK/src"
    fi
}

step_done() { [ -f "$STAMPS/$1" ]; }
mark_done() { date -u +%FT%TZ > "$STAMPS/$1"; }

extract "binutils-$BINUTILS_VERSION.tar.xz" "binutils-$BINUTILS_VERSION"
extract "linux-$LINUX_VERSION.tar.xz" "linux-$LINUX_VERSION"
extract "gcc-$GCC_VERSION.tar.xz" "gcc-$GCC_VERSION"
extract "glibc-$GLIBC_VERSION.tar.xz" "glibc-$GLIBC_VERSION"

# ---------------------------------------------------------------- binutils
if ! step_done binutils; then
    log "Building i686 binutils $BINUTILS_VERSION"
    rm -rf "$WORK/build/binutils" && mkdir -p "$WORK/build/binutils"
    cd "$WORK/build/binutils"
    "$WORK/src/binutils-$BINUTILS_VERSION/configure" \
        --target="$TARGET" \
        --prefix="$PREFIX" \
        --with-sysroot="$SYSROOT" \
        --disable-nls \
        --disable-werror \
        --disable-gdb \
        --disable-gdbserver \
        --disable-sim \
        --disable-libdecnumber \
        --disable-readline \
        --enable-deterministic-archives \
        --enable-gold=no \
        MAKEINFO=true
    make -j"$JOBS" MAKEINFO=true
    make install MAKEINFO=true
    mark_done binutils
fi

# ------------------------------------------------------------ Linux headers
# The x86_64 headers_install tree contains both the 32-bit and 64-bit x86 UAPI
# headers (asm/unistd_32.h, asm/unistd_64.h, ...), which is what glibc i686
# consumes as well.
if ! step_done headers; then
    log "Installing Linux $LINUX_VERSION headers for i686"
    make -C "$WORK/src/linux-$LINUX_VERSION" ARCH=x86_64 headers_install INSTALL_HDR_PATH="$SYSROOT/usr"
    mark_done headers
fi

# -------------------------------------------------------------- GCC stage 1
if ! step_done gcc-pass1; then
    log "Building GCC $GCC_VERSION for i686 (stage 1)"
    cd "$WORK/src/gcc-$GCC_VERSION"
    if [ ! -f gmp/configure ]; then
        ./contrib/download_prerequisites
    fi
    rm -rf "$WORK/build/gcc-pass1" && mkdir -p "$WORK/build/gcc-pass1"
    cd "$WORK/build/gcc-pass1"
    "$WORK/src/gcc-$GCC_VERSION/configure" \
        --target="$TARGET" \
        --prefix="$PREFIX" \
        --with-sysroot="$SYSROOT" \
        --with-newlib \
        --without-headers \
        --enable-languages=c \
        --disable-shared \
        --disable-threads \
        --disable-libatomic \
        --disable-libgomp \
        --disable-libquadmath \
        --disable-libssp \
        --disable-libvtv \
        --with-arch="${X86_32_ARCH:-pentium4}" \
        --with-tune=generic \
        --disable-multilib \
        --disable-bootstrap \
        --disable-nls \
        --disable-werror \
        --disable-libsanitizer \
        --disable-libcc1
    make -j"$JOBS" all-gcc all-target-libgcc
    make install-gcc install-target-libgcc
    mark_done gcc-pass1
fi

# -------------------------------------------------------------------- glibc
if ! step_done glibc; then
    log "Building glibc $GLIBC_VERSION for i686 (runtime /lib, libs /usr/lib32)"
    rm -rf "$WORK/build/glibc" && mkdir -p "$WORK/build/glibc"
    cd "$WORK/build/glibc"
    # CXX=false: stage-1 gcc has no C++ frontend/libstdc++ yet; avoid picking up
    # the x86-64 host g++ for build helpers.
    CFLAGS="-O3 -pipe" CC="$TARGET-gcc" CXX=false AR="$TARGET-ar" RANLIB="$TARGET-ranlib" \
    "$WORK/src/glibc-$GLIBC_VERSION/configure" \
        --prefix=/usr \
        --host="$TARGET" \
        --with-headers="$SYSROOT/usr/include" \
        --enable-kernel="$GLIBC_MIN_KERNEL" \
        --libdir=/usr/lib32 \
        --libexecdir=/usr/lib32 \
        --disable-nscd \
        --disable-profile \
        --disable-werror
    make -j"$JOBS"
    make install DESTDIR="$SYSROOT"
    # i686 glibc keeps its runtime shared objects and loader in /lib (slibdir
    # /lib, rtlddir /lib) and development files in /usr/lib32 (libdir). Expose
    # that libdir as /usr/lib inside the build sysroot so GCC's default target
    # search path finds crt1.o/-lc; this symlink stays inside toolchain32 and
    # is never shipped in packages.
    [ -e "$SYSROOT/lib/ld-linux.so.2" ] || {
        find "$SYSROOT" -name 'ld-linux.so.2' -o -name 'libc.so.6' >&2 || true
        die "i686 dynamic loader missing from $SYSROOT/lib"
    }
    if [ ! -e "$SYSROOT/usr/lib" ] && [ ! -L "$SYSROOT/usr/lib" ]; then
        ln -s lib32 "$SYSROOT/usr/lib"
    fi
    mark_done glibc
fi

# -------------------------------------------------------------- GCC stage 2
if ! step_done gcc-pass2; then
    log "Building GCC $GCC_VERSION for i686 (stage 2: C, C++, libstdc++)"
    # Keep the sysroot absolute; see the explanation in toolchain/build.sh.
    sed -i 's/-DTARGET_SYSTEM_ROOT_RELOCATABLE//g' \
        "$WORK/src/gcc-$GCC_VERSION/gcc/configure"
    rm -rf "$WORK/build/gcc-pass2" && mkdir -p "$WORK/build/gcc-pass2"
    cd "$WORK/build/gcc-pass2"
    "$WORK/src/gcc-$GCC_VERSION/configure" \
        --target="$TARGET" \
        --prefix="$PREFIX" \
        --with-sysroot="$SYSROOT" \
        --enable-languages=c,c++ \
        --enable-shared \
        --enable-threads=posix \
        --with-arch="${X86_32_ARCH:-pentium4}" \
        --with-tune=generic \
        --with-pkgversion="Kelp Linux $KELP_VERSION" \
        --disable-multilib \
        --disable-bootstrap \
        --disable-nls \
        --disable-werror \
        --disable-libsanitizer
    make -j"$JOBS"
    make install
    mark_done gcc-pass2
fi

# ----------------------------------------------------------------- validate
if ! step_done validate; then
    log "Validating 32-bit toolchain"
    tmp="$(mktemp -d)"
    cat > "$tmp/hello.c" <<'EOF'
#include <stdio.h>
#include <string.h>
int main(void) {
    char buf[64];
    snprintf(buf, sizeof buf, "kelp-toolchain32-ok");
    printf("%s\n", buf);
    return strcmp(buf, "kelp-toolchain32-ok");
}
EOF
    "$TARGET-gcc" -O3 "$tmp/hello.c" -o "$tmp/hello-dyn"
    "$TARGET-gcc" -O3 -static "$tmp/hello.c" -o "$tmp/hello-static"
    loader=$(find "$SYSROOT" -name 'ld-linux.so.2' -type f | head -1)
    [ -n "$loader" ] || die "i686 dynamic loader missing from sysroot"
    out=$("$loader" --library-path "$SYSROOT/usr/lib32:$SYSROOT/lib" "$tmp/hello-dyn")
    [ "$out" = "kelp-toolchain32-ok" ] || die "32-bit dynamic test binary failed: $out"
    out=$("$tmp/hello-static")
    [ "$out" = "kelp-toolchain32-ok" ] || die "32-bit static test binary failed: $out"
    machine=$(readelf -h "$tmp/hello-dyn" | awk -F: '/Machine:/{gsub(/^ +/, "", $2); print $2}')
    case "$machine" in
        *80386*) ;;
        *) die "32-bit test binary has unexpected machine: $machine" ;;
    esac
    echo "  interpreter: $(readelf -l "$tmp/hello-dyn" | sed -n 's/.*interpreter: \([^]]*\).*/\1/p')"
    echo "  loader:      $loader"
    echo "  default march: $("$TARGET-gcc" -Q --help=target 2>/dev/null | awk '/-march=/{print $2; exit}')"
    echo "  gcc: $("$TARGET-gcc" -dumpfullversion)  binutils: $("$TARGET-ld" --version | head -1 | awk '{print $NF}')  glibc: $("$loader" --version | head -1 | awk '{print $NF}')"
    rm -rf "$tmp"
    mark_done validate
fi

# Shrink the cached toolchain: docs and static C++ archives are not needed to
# build the distribution, but the compiler and glibc runtime are.
rm -rf "$PREFIX/share/info" "$PREFIX/share/man" "$PREFIX/share/doc" "$PREFIX/share/gdb" 2>/dev/null || true
find "$PREFIX" -name '*.pyc' -delete 2>/dev/null || true

config_hash=$(cat "$ROOT/config/versions.env" "$ROOT/toolchain/build32.sh" | sha256sum | awk '{print $1}')
echo "$config_hash" > "$PREFIX/.kelp-toolchain"
log "32-bit toolchain ready: $PREFIX ($(du -sh "$PREFIX" | cut -f1))"
