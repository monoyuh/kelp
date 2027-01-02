#!/usr/bin/env bash
# Shared helpers for Kelp build scripts. Source this file; do not run it.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/versions.env
source "$ROOT/config/versions.env"

# Everything generated lands under build/ (git-ignored) so the source tree
# stays clean and CI can cache pieces independently.
BUILD="${BUILD_DIR:-$ROOT/build}"
SOURCES="${SOURCES_DIR:-$BUILD/sources}"
TOOLCHAIN="${TOOLCHAIN_DIR:-$BUILD/toolchain}"
SYSROOT="$TOOLCHAIN/$TARGET"
REPO_OUT="${REPO_DIR:-$BUILD/repo}"
WORK="${WORK_DIR:-$BUILD/work}"
BIN_OUT="$BUILD/bin"
KERNEL_OUT="$BUILD/kernel"
ARCH="x86_64"
JOBS="${JOBS:-$(nproc)}"

# Speed-first package builds: no hardening flags are added anywhere, and
# every autoconf/make (and env-honouring CMake) recipe inherits -O3 plus
# cheap, aggressive code generation and linking:
#   -fno-plt            direct GOT calls instead of PLT stubs
#   -Wl,-O1,--as-needed link-time optimization and drop unused libs
# The cross GCC already defaults to -march=x86-64-v3, so no -march is needed.
# Meson recipes and recipes with explicit flag lists do not inherit CFLAGS;
# their buildtype=release already selects -O3.
export CFLAGS="${CFLAGS:--O3 -pipe -fno-plt}"
export CXXFLAGS="${CXXFLAGS:--O3 -pipe -fno-plt}"
export LDFLAGS="${LDFLAGS:--Wl,-O1,--as-needed}"

# The cross toolchain's binutils and gcc are on PATH for every build step.
case ":$PATH:" in
    *":$TOOLCHAIN/bin:"*) ;;
    *) export PATH="$TOOLCHAIN/bin:$PATH" ;;
esac

# ccache masquerade: put symlinks named like the cross compiler first on PATH
# so every recipe (autoconf, kbuild, OpenSSL, wpa_supplicant, Firefox) is
# cached without changing its CC invocation. This must come *after* adding the
# toolchain directory above, otherwise the real cross-gcc wins and ccache is
# never invoked. Purely a build-time cache; output is identical.
if command -v ccache >/dev/null 2>&1; then
    ccache_bin="$(command -v ccache)"
    ccache_shims="$BUILD/ccache-bin"
    mkdir -p "$ccache_shims"
    for tool in gcc g++; do
        ln -sfn "$ccache_bin" "$ccache_shims/$TARGET-$tool"
    done
    export CCACHE_DIR="${CCACHE_DIR:-$BUILD/cache/ccache}"
    mkdir -p "$CCACHE_DIR"
    export CCACHE_BASEDIR="${CCACHE_BASEDIR:-$ROOT}"
    export CCACHE_NOHASHDIR=1
    export CCACHE_COMPILERCHECK="${CCACHE_COMPILERCHECK:-content}"
    export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-1G}"
    case ":$PATH:" in
        *":$ccache_shims:"*) ;;
        *) export PATH="$ccache_shims:$PATH" ;;
    esac
fi

log() { printf '\033[1;36m==>\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# Fetch a pinned source tarball into $SOURCES and verify its SHA-256 against
# config/sources.sha256.
fetch_source() {
    local file="$1" url="$2" expected got
    mkdir -p "$SOURCES"
    expected=$(pinned_sha256 "$file")
    if [ -s "$SOURCES/$file" ] \
        && [ "$(sha256sum "$SOURCES/$file" | awk '{print $1}')" = "$expected" ]; then
        return 0
    fi
    # A cached file that fails verification is stale or truncated; drop it
    # and fetch again instead of failing every later run on the bad copy.
    rm -f "$SOURCES/$file" "$SOURCES/$file.part"
    log "Fetching $file"
    curl -fL --retry 3 --retry-delay 2 --connect-timeout 20 \
        --speed-limit 1024 --speed-time 60 --max-time 600 \
        -o "$SOURCES/$file.part" "$url"
    got=$(sha256sum "$SOURCES/$file.part" | awk '{print $1}')
    if [ "$got" != "$expected" ]; then
        rm -f "$SOURCES/$file.part"
        die "checksum mismatch for $file"
    fi
    mv "$SOURCES/$file.part" "$SOURCES/$file"
}

pinned_sha256() {
    local file="$1" line
    line=$(grep -F "  $file" "$ROOT/config/sources.sha256" || true)
    [ -n "$line" ] || die "no checksum pinned for $file in config/sources.sha256"
    printf '%s\n' "${line%% *}"
}

verify_source() {
    local file="$1"
    local expected got
    expected=$(pinned_sha256 "$file")
    got=$(sha256sum "$SOURCES/$file" 2>/dev/null | awk '{print $1}')
    [ "$got" = "$expected" ] || die "checksum mismatch for $file"
}

# Extract $SOURCES/<archive> once into $WORK/src/<dirname>.
extract_source() {
    local archive="$1" dirname="$2"
    if [ ! -d "$WORK/src/$dirname" ]; then
        mkdir -p "$WORK/src"
        log "Extracting $archive"
        tar -xf "$SOURCES/$archive" -C "$WORK/src"
    fi
    echo "$WORK/src/$dirname"
}

# Require the toolchain produced by toolchain/build.sh.
# Merge earlier staged package trees into one private prefix and point the
# cross build's pkg-config/compiler/linker at it. Used by the staged X11
# recipes so host libraries are never picked up.
# Usage: stage_deps_prefix OUTDIR PKG...
stage_deps_prefix() {
    local out="$1"; shift
    local dep
    for dep in "$@"; do
        [ -d "$WORK/stage/$dep/usr" ] \
            || die "missing staged dependency: $dep (build it first)"
    done
    rm -rf "$out"
    mkdir -p "$out"
    for dep in "$@"; do
        cp -a "$WORK/stage/$dep/." "$out/"
    done
    # libtool archives embed the dependency's install libdir (/usr/lib) and
    # break cross-staged links; pkg-config supplies the correct flags instead.
    find "$out" -name '*.la' -delete
    export PKG_CONFIG_LIBDIR="$out/usr/lib/pkgconfig:$out/usr/share/pkgconfig"
    export PKG_CONFIG_PATH=""
    export PKG_CONFIG_SYSROOT_DIR="$out"
    export CPPFLAGS="${CPPFLAGS:-} -I$out/usr/include"
    export LDFLAGS="${LDFLAGS:-} -L$out/usr/lib -Wl,-rpath-link,$out/usr/lib"
}

require_toolchain() {
    [ -x "$TOOLCHAIN/bin/$TARGET-gcc" ] || die "toolchain missing at $TOOLCHAIN (run ./toolchain/build.sh first)"
    [ -f "$SYSROOT/usr/lib/libc.so.6" ] || [ -f "$SYSROOT/lib64/libc.so.6" ] \
        || die "glibc runtime missing from $SYSROOT"
}
