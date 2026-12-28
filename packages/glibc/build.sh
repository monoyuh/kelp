#!/usr/bin/env bash
# glibc — the C library from the Peregrine toolchain sysroot.
#
# Runtime libraries, the dynamic loader, headers, startup files and linker
# scripts all live under /usr/lib; /lib64/ld-linux-x86-64.so.2 is the
# canonical interpreter path and points at the real loader in /usr/lib.
set -euo pipefail

[ -f "$SYSROOT/usr/lib/libc.so.6" ] || {
    echo "glibc: $SYSROOT/usr/lib/libc.so.6 not found; check the toolchain sysroot layout" >&2
    find "$SYSROOT" -maxdepth 3 \( -name 'libc.so.6' -o -name 'ld-linux*' \) >&2 || true
    exit 1
}

mkdir -p "$STAGE/usr" "$STAGE/lib64"
cp -a "$SYSROOT/usr/lib" "$STAGE/usr/lib"
cp -a "$SYSROOT/usr/include" "$STAGE/usr/include"

if [ -f "$SYSROOT/usr/lib/ld-linux-x86-64.so.2" ]; then
    ln -sfn ../usr/lib/ld-linux-x86-64.so.2 "$STAGE/lib64/ld-linux-x86-64.so.2"
elif [ -f "$SYSROOT/lib64/ld-linux-x86-64.so.2" ]; then
    # Toolchain put the loader directly in /lib64; keep it there and expose it
    # to the linker through /usr/lib.
    cp -a "$SYSROOT/lib64/ld-linux-x86-64.so.2" "$STAGE/usr/lib/"
    ln -sfn ../usr/lib/ld-linux-x86-64.so.2 "$STAGE/lib64/ld-linux-x86-64.so.2"
else
    echo "glibc: dynamic loader not found in sysroot" >&2
    exit 1
fi

# Drop files that are only useful to the compiler that built glibc.
rm -rf "$STAGE/usr/lib/gconv/gconv-modules.cache" \
       "$STAGE/usr/lib/libc_malloc_debug.so" 2>/dev/null || true

echo "glibc: staged $(du -sh "$STAGE" | cut -f1)"
