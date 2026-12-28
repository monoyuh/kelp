#!/usr/bin/env bash
# Helpers for GitHub Actions toolchain cache keys.
#
# The toolchain cache must depend only on inputs that actually build the
# toolchain (binutils/GCC/glibc/Linux versions, Peregrine version string and
# their checksums), not on unrelated package versions or package checksums.
#
# Usage: toolchain-cache.sh key|check|stamp
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config/versions.env
source "$ROOT/config/versions.env"

key() {
    {
        cat "$ROOT/toolchain/build.sh"
        grep -E '^(BINUTILS|GCC|GLIBC|LINUX|PEREGRINE)_VERSION=' "$ROOT/config/versions.env"
        grep -E '^[0-9a-f]{64}  (binutils|gcc|glibc|linux)-.*\.tar\.xz$' "$ROOT/config/sources.sha256"
    } | sha256sum | awk '{print $1}'
}

dir="${TOOLCHAIN_DIR:-$ROOT/build/toolchain}"
case "${1:-}" in
    key)
        key
        ;;
    check)
        [ -d "$dir" ] || exit 0
        want="$(key)"
        marker="$dir/.cache-toolchain-hash"
        if [ -f "$marker" ]; then
            got="$(cat "$marker")"
            if [ "$got" != "$want" ]; then
                echo "toolchain cache hash mismatch ($got != $want); rebuilding"
                rm -rf "$dir"
            fi
        elif ! "$dir/bin/$TARGET-gcc" --version 2>/dev/null | head -1 | grep -q " $GCC_VERSION"; then
            # Legacy v1 caches predate the marker; accept only if they match
            # the current GCC version (the transition from the old cache key).
            echo "legacy toolchain cache does not match GCC $GCC_VERSION; rebuilding"
            rm -rf "$dir"
        fi
        ;;
    stamp)
        if [ -x "$dir/bin/$TARGET-gcc" ]; then
            key > "$dir/.cache-toolchain-hash"
        fi
        ;;
    *)
        echo "usage: $0 key|check|stamp" >&2
        exit 2
        ;;
esac
