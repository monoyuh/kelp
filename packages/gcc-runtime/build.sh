#!/usr/bin/env bash
# gcc-runtime — libstdc++.so.6 and libgcc_s.so.1 for dynamically linked
# C++ and Rust programs. The cross toolchain keeps its target libraries
# outside the sysroot, so search both trees.
set -euo pipefail

mkdir -p "$STAGE/usr/lib"
found=0
for dir in "$SYSROOT/usr/lib" "$SYSROOT/lib64" "$SYSROOT/lib" \
           "$TOOLCHAIN/$TARGET/lib" "$TOOLCHAIN/$TARGET/lib64" \
           "$TOOLCHAIN/lib64"; do
    [ -d "$dir" ] || continue
    if [ "$found" = 0 ] && compgen -G "$dir/libstdc++.so.6*" >/dev/null; then
        cp -a "$dir"/libstdc++.so.6* "$STAGE/usr/lib/"
        found=1
    fi
    if [ -f "$dir/libgcc_s.so.1" ] && [ ! -e "$STAGE/usr/lib/libgcc_s.so.1" ]; then
        cp -a "$dir/libgcc_s.so.1" "$STAGE/usr/lib/"
    fi
done

if [ ! -e "$STAGE/usr/lib/libstdc++.so.6" ] || [ ! -e "$STAGE/usr/lib/libgcc_s.so.1" ]; then
    echo "gcc-runtime: runtime libraries not found under $TOOLCHAIN" >&2
    find "$TOOLCHAIN" -name 'libstdc++.so.6*' -o -name 'libgcc_s.so.1' >&2 || true
    exit 1
fi
echo "gcc-runtime: staged $(ls "$STAGE/usr/lib" | tr '\n' ' ')"
