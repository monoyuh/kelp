#!/usr/bin/env bash
# Shared helpers for 32-bit multilib (`lib32-*`) packages. Source this file;
# do not run it. The 64-bit helpers in lib.sh remain available.
#
# The 32-bit toolchain lives in build/toolchain32 and targets
# i686-linux-gnu. Runtime libraries are installed into /lib (glibc) and
# /usr/lib32 (everything else); glibc's built-in search path is /lib:/usr/lib32.

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TARGET32="${TARGET32:-i686-linux-gnu}"
TOOLCHAIN32="${TOOLCHAIN32_DIR:-$BUILD/toolchain32}"
SYSROOT32="$TOOLCHAIN32/$TARGET32"
LIBDIR32="/usr/lib32"
X86_32_ARCH="${X86_32_ARCH:-pentium4}"

export TARGET32 TOOLCHAIN32 SYSROOT32 LIBDIR32 X86_32_ARCH

# Put the i686 compiler ahead of the x86-64 cross compiler on PATH.
case ":$PATH:" in
    *":$TOOLCHAIN32/bin:"*) ;;
    *) export PATH="$TOOLCHAIN32/bin:$PATH" ;;
esac

# ccache masquerade for i686 gcc/g++ as well. lib.sh has already created the
# shims directory and placed it first on PATH when ccache is available.
if command -v ccache >/dev/null 2>&1; then
    ccache_bin="$(command -v ccache)"
    ccache_shims="$BUILD/ccache-bin"
    mkdir -p "$ccache_shims"
    for tool in gcc g++; do
        ln -sfn "$ccache_bin" "$ccache_shims/$TARGET32-$tool"
    done
fi

require_toolchain32() {
    [ -x "$TOOLCHAIN32/bin/$TARGET32-gcc" ] \
        || die "32-bit toolchain missing at $TOOLCHAIN32 (run ./toolchain/build32.sh first)"
    [ -f "$SYSROOT32/lib/libc.so.6" ] \
        || die "32-bit glibc runtime missing from $SYSROOT32/lib"
}

# Merge staged dependency trees (64-bit header-only packages and lib32-*
# runtime/build packages) into one private build prefix for a 32-bit recipe.
# Usage: stage_deps32 OUTDIR PKG...
stage_deps32() {
    local out="$1"; shift
    local dep
    for dep in "$@"; do
        [ -d "$WORK/stage/$dep/usr" ] || [ -d "$WORK/stage/$dep/lib" ] \
            || die "missing staged dependency: $dep (build it first)"
    done
    rm -rf "$out"
    mkdir -p "$out"
    for dep in "$@"; do
        cp -a "$WORK/stage/$dep/." "$out/"
    done
    find "$out" -name '*.la' -delete
    export PKG_CONFIG_LIBDIR="$out$LIBDIR32/pkgconfig:$out/usr/lib/pkgconfig:$out/usr/share/pkgconfig"
    export PKG_CONFIG_PATH=""
    export PKG_CONFIG_SYSROOT_DIR="$out"
    export CPPFLAGS="${CPPFLAGS:-} -I$out/usr/include"
    export LDFLAGS="${LDFLAGS:-} -L$out$LIBDIR32 -Wl,-rpath-link,$out$LIBDIR32"
}
