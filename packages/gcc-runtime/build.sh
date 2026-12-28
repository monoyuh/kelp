#!/usr/bin/env bash
# gcc-runtime — GCC's target runtime libraries (libstdc++, libgcc_s, libgomp,
# libatomic) for dynamically linked C++ and Rust programs. With a sysrooted
# cross toolchain they may sit in the toolchain or in the sysroot depending on
# GCC's install layout, so search every plausible directory and take the
# first copy of each file.
set -euo pipefail

mkdir -p "$STAGE/usr/lib"
patterns=(libstdc++.so* libgcc_s.so* libgomp.so* libatomic.so* libquadmath.so*)
for dir in "$TOOLCHAIN/$TARGET/lib" "$TOOLCHAIN/$TARGET/lib64" \
           "$TOOLCHAIN/lib64" "$TOOLCHAIN/lib" \
           "$TOOLCHAIN"/lib/gcc/"$TARGET"/* \
           "$SYSROOT/lib64" "$SYSROOT/usr/lib64" "$SYSROOT/usr/lib" "$SYSROOT/lib"; do
    [ -d "$dir" ] || continue
    for pat in "${patterns[@]}"; do
        for f in "$dir"/$pat; do
            [ -e "$f" ] || [ -L "$f" ] || continue
            base="$(basename "$f")"
            # -n: keep the copy found in the earlier (more specific) directory.
            cp -an "$f" "$STAGE/usr/lib/$base"
        done
    done
done

if [ ! -e "$STAGE/usr/lib/libgcc_s.so.1" ] || [ ! -e "$STAGE/usr/lib/libstdc++.so.6" ]; then
    echo "gcc-runtime: runtime libraries not found under $TOOLCHAIN" >&2
    find "$TOOLCHAIN" \( -name 'libstdc++.so.6*' -o -name 'libgcc_s.so.1' \) >&2 || true
    exit 1
fi
# A dangling symlink (target not copied in the same pass) would be useless.
for link in "$STAGE/usr/lib"/*; do
    [ -L "$link" ] || continue
    [ -e "$link" ] || { echo "gcc-runtime: dangling symlink $(basename "$link")" >&2; exit 1; }
done
echo "gcc-runtime: staged $(ls "$STAGE/usr/lib" | tr '\n' ' ')"
