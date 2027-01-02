#!/usr/bin/env bash
# Helpers for GitHub Actions 32-bit toolchain cache keys.
#
# Mirrors toolchain-cache.sh for the separate i686-linux-gnu toolchain built by
# toolchain/build32.sh. Kept independent so adding multilib support does not
# invalidate the existing x86-64 toolchain cache.
#
# Usage: toolchain32-cache.sh key|check|stamp
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/versions.env
source "$ROOT/config/versions.env"

TARGET="${TARGET32:-i686-linux-gnu}"

key() {
    {
        cat "$ROOT/toolchain/build32.sh"
        grep -E '^(BINUTILS|GCC|GLIBC|LINUX|KELP)_VERSION=|^(TARGET32|X86_32_ARCH)=' "$ROOT/config/versions.env"
        grep -E '^[0-9a-f]{64}  (binutils|gcc|glibc|linux)-.*\.tar\.xz$' "$ROOT/config/sources.sha256"
    } | sha256sum | awk '{print $1}'
}

dir="${TOOLCHAIN32_DIR:-$ROOT/build/toolchain32}"
case "${1:-}" in
    key)
        key
        ;;
    check)
        [ -d "$dir" ] || exit 0
        want="$(key)"
        marker="$dir/.cache-toolchain32-hash"
        if [ -f "$marker" ]; then
            got="$(cat "$marker")"
            if [ "$got" != "$want" ]; then
                echo "32-bit toolchain cache hash mismatch ($got != $want); rebuilding"
                rm -rf "$dir"
            fi
        elif ! "$dir/bin/$TARGET-gcc" --version 2>/dev/null | head -1 | grep -q " $GCC_VERSION"; then
            echo "32-bit toolchain cache does not match GCC $GCC_VERSION; rebuilding"
            rm -rf "$dir"
        fi
        ;;
    stamp)
        if [ -x "$dir/bin/$TARGET-gcc" ]; then
            key > "$dir/.cache-toolchain32-hash"
        fi
        ;;
    *)
        echo "usage: $0 key|check|stamp" >&2
        exit 2
        ;;
esac
