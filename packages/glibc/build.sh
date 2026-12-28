#!/usr/bin/env bash
# glibc — the C library from the Peregrine toolchain sysroot.
#
# On x86-64 glibc installs its runtime shared objects and dynamic loader into
# the "shared library directory" (here /lib64) and its development files
# (crt*.o, *.a, linker scripts, headers) into /usr/lib and /usr/include.
# /lib64 and /usr/lib are both in the loader's built-in search path
# (default-rpath = slibdir:libdir). GCC runtime libraries are owned by the
# gcc-runtime package instead, so they are excluded here.
set -euo pipefail

if [ -f "$SYSROOT/lib64/libc.so.6" ]; then
    rtdir="$SYSROOT/lib64"
    rtdest="$STAGE/lib64"
elif [ -f "$SYSROOT/usr/lib/libc.so.6" ]; then
    rtdir="$SYSROOT/usr/lib"
    rtdest="$STAGE/usr/lib"
else
    echo "glibc: no libc.so.6 under $SYSROOT/lib64 or $SYSROOT/usr/lib" >&2
    find "$SYSROOT" -maxdepth 3 \( -name 'libc.so.6' -o -name 'ld-linux*' \) >&2 || true
    exit 1
fi

mkdir -p "$rtdest" "$STAGE/usr/lib"
cp -a "$rtdir/." "$rtdest/"
cp -a "$SYSROOT/usr/lib/." "$STAGE/usr/lib/"
cp -a "$SYSROOT/usr/include" "$STAGE/usr/include"

# GCC runtime libraries live in /usr/lib via gcc-runtime, never in glibc.
rm -f "$rtdest"/libgcc_s.so* "$rtdest"/libstdc++.so* "$rtdest"/libgomp.so* \
      "$rtdest"/libatomic.so* "$rtdest"/libquadmath.so* "$rtdest"/libitm.so* \
      "$rtdest"/libssp.so* 2>/dev/null || true
rm -f "$STAGE/usr/lib"/libgcc_s.so* "$STAGE/usr/lib"/libstdc++.so* \
      "$STAGE/usr/lib"/libgomp.so* "$STAGE/usr/lib"/libatomic.so* \
      "$STAGE/usr/lib"/libquadmath.so* 2>/dev/null || true

# The canonical interpreter path is /lib64/ld-linux-x86-64.so.2. If glibc put
# the real loader in /usr/lib, expose it there through a relative symlink.
if [ "$rtdir" = "$SYSROOT/usr/lib" ] && [ -f "$STAGE/usr/lib/ld-linux-x86-64.so.2" ]; then
    mkdir -p "$STAGE/lib64"
    ln -sfn ../usr/lib/ld-linux-x86-64.so.2 "$STAGE/lib64/ld-linux-x86-64.so.2"
fi
[ -e "$STAGE/lib64/ld-linux-x86-64.so.2" ] || [ -L "$STAGE/lib64/ld-linux-x86-64.so.2" ] || {
    echo "glibc: dynamic loader missing from staged package" >&2
    exit 1
}

rm -f "$STAGE/usr/lib/gconv/gconv-modules.cache" 2>/dev/null || true
echo "glibc: staged $(du -sh "$STAGE" | cut -f1) (runtime in /${rtdest#"$STAGE/"})"
