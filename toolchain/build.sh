#!/usr/bin/env bash
# Kelp Linux — bootstrap the x86_64-linux-gnu toolchain from source.
#
# Builds a self-contained cross toolchain with glibc (no musl anywhere):
#   binutils -> Linux headers -> gcc (stage 1) -> glibc -> gcc (stage 2)
#
# The compiler defaults to the Haswell-level baseline (x86-64-v3) and is
# deliberately built without PIE or stack-protector defaults: Kelp chooses
# speed over hardening, so every later package gets the fast defaults.
# Userland is compiled at -O3 wherever a recipe honours CFLAGS.
#
# Usage: ./toolchain/build.sh
# Env:   JOBS, BUILD_DIR (default ./build), SOURCES_DIR, CACHE_DIR, TOOLCHAIN_DIR
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/versions.env
source "$ROOT/config/versions.env"

BUILD_ROOT="${BUILD_DIR:-$ROOT/build}"
SOURCES="${SOURCES_DIR:-$BUILD_ROOT/sources}"
CACHE="${CACHE_DIR:-$BUILD_ROOT/cache}"
PREFIX="${TOOLCHAIN_DIR:-$BUILD_ROOT/toolchain}"
SYSROOT="$PREFIX/$TARGET"
JOBS="${JOBS:-$(nproc)}"
STAMPS="$PREFIX/.stamps"
WORK="$CACHE/toolchain"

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

log "Fetching toolchain sources"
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
    log "Building binutils $BINUTILS_VERSION"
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
if ! step_done headers; then
    log "Installing Linux $LINUX_VERSION headers"
    make -C "$WORK/src/linux-$LINUX_VERSION" ARCH=x86_64 headers_install INSTALL_HDR_PATH="$SYSROOT/usr"
    mark_done headers
fi

# -------------------------------------------------------------- GCC stage 1
if ! step_done gcc-pass1; then
    log "Building GCC $GCC_VERSION (stage 1)"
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
    log "Building glibc $GLIBC_VERSION"
    rm -rf "$WORK/build/glibc" && mkdir -p "$WORK/build/glibc"
    cd "$WORK/build/glibc"
    # CXX=false: the stage-1 compiler has no C++ frontend yet (and no
    # libstdc++), so glibc must not pick up the *host* g++ for its test
    # helpers. configure detects the unusable C++ compiler and builds its
    # support helpers in C instead.
    CFLAGS="-O3 -pipe" CC="$TARGET-gcc" CXX=false AR="$TARGET-ar" RANLIB="$TARGET-ranlib" \
    "$WORK/src/glibc-$GLIBC_VERSION/configure" \
        --prefix=/usr \
        --host="$TARGET" \
        --with-headers="$SYSROOT/usr/include" \
        --enable-kernel="$GLIBC_MIN_KERNEL" \
        --libdir=/usr/lib \
        --libexecdir=/usr/lib \
        --disable-nscd \
        --disable-profile \
        --disable-werror
    make -j"$JOBS"
    make install DESTDIR="$SYSROOT"
    # Normalise the dynamic loader location. GCC's x86-64 link spec asks for
    # /lib64/ld-linux-x86-64.so.2 at runtime; keep the real file in /usr/lib
    # and expose it through the canonical /lib64 path.
    if [ -f "$SYSROOT/usr/lib/ld-linux-x86-64.so.2" ]; then
        mkdir -p "$SYSROOT/lib64"
        ln -sfn ../usr/lib/ld-linux-x86-64.so.2 "$SYSROOT/lib64/ld-linux-x86-64.so.2"
    fi
    mark_done glibc
fi

# -------------------------------------------------------------- GCC stage 2
if ! step_done gcc-pass2; then
    log "Building GCC $GCC_VERSION (stage 2: C, C++, libstdc++)"
    # GCC's gcc/configure adds -DTARGET_SYSTEM_ROOT_RELOCATABLE whenever the
    # sysroot lies inside --prefix. In the build tree the driver then
    # "relocates" the sysroot to build/gcc-pass2/$TARGET (which exists as the
    # target-library build directory) and loses usr/include. The toolchain is
    # installed at a fixed absolute prefix anyway, so keep the sysroot
    # absolute by patching the relocation define out before configuring.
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
        --with-arch="$X86_64_LEVEL" \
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
    log "Validating toolchain"
    tmp="$(mktemp -d)"
    cat > "$tmp/hello.c" <<'EOF'
#include <stdio.h>
#include <string.h>
int main(void) {
    char buf[64];
    snprintf(buf, sizeof buf, "kelp-toolchain-ok");
    printf("%s\n", buf);
    return strcmp(buf, "kelp-toolchain-ok");
}
EOF
    "$TARGET-gcc" -O3 "$tmp/hello.c" -o "$tmp/hello-dyn"
    "$TARGET-gcc" -O3 -static "$tmp/hello.c" -o "$tmp/hello-static"
    loader=$(find "$SYSROOT" -name 'ld-linux-x86-64.so.2' -type f | head -1)
    [ -n "$loader" ] || die "dynamic loader missing from sysroot"
    out=$("$loader" --library-path "$SYSROOT/usr/lib" "$tmp/hello-dyn")
    [ "$out" = "kelp-toolchain-ok" ] || die "dynamic test binary failed: $out"
    out=$("$tmp/hello-static")
    [ "$out" = "kelp-toolchain-ok" ] || die "static test binary failed: $out"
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

config_hash=$(cat "$ROOT/config/versions.env" "$ROOT/toolchain/build.sh" | sha256sum | awk '{print $1}')
echo "$config_hash" > "$PREFIX/.kelp-toolchain"
log "Toolchain ready: $PREFIX ($(du -sh "$PREFIX" | cut -f1))"
