#!/usr/bin/env bash
# lib32-gcc-runtime — 32-bit GCC target runtime libraries (libstdc++, libgcc_s,
# libgomp, libatomic) installed into /usr/lib32 for 32-bit games and Mesa.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

mkdir -p "$STAGE/usr/lib32"
patterns=(libstdc++.so* libgcc_s.so* libgomp.so* libatomic.so* libquadmath.so*)
for dir in "$TOOLCHAIN32/$TARGET32/lib" "$TOOLCHAIN32/$TARGET32/lib32" \
           "$TOOLCHAIN32/$TARGET32/lib64" "$TOOLCHAIN32/lib32" \
           "$TOOLCHAIN32/lib64" "$TOOLCHAIN32/lib" \
           "$TOOLCHAIN32"/lib/gcc/"$TARGET32"/* \
           "$TOOLCHAIN32"/lib/gcc/"$TARGET32"/*/32 \
           "$SYSROOT32/lib32" "$SYSROOT32/usr/lib32" "$SYSROOT32/lib"; do
    [ -d "$dir" ] || continue
    for pat in "${patterns[@]}"; do
        for f in "$dir"/$pat; do
            [ -e "$f" ] || [ -L "$f" ] || continue
            base="$(basename "$f")"
            case "$base" in *.py) continue ;; esac
            cp -an "$f" "$STAGE/usr/lib32/$base"
        done
    done
done

if [ ! -e "$STAGE/usr/lib32/libgcc_s.so.1" ] || [ ! -e "$STAGE/usr/lib32/libstdc++.so.6" ]; then
    echo "lib32-gcc-runtime: runtime libraries not found under $TOOLCHAIN32" >&2
    find "$TOOLCHAIN32" \( -name 'libstdc++.so.6*' -o -name 'libgcc_s.so.1' \) >&2 || true
    exit 1
fi

strip="$TOOLCHAIN32/bin/$TARGET32-strip"
[ -x "$strip" ] || { echo "lib32-gcc-runtime: missing $strip" >&2; exit 1; }
for f in "$STAGE/usr/lib32"/*; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    if [ "$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')" = "7f454c46" ]; then
        "$strip" --strip-unneeded "$f"
    fi
done
for link in "$STAGE/usr/lib32"/*; do
    [ -L "$link" ] || continue
    [ -e "$link" ] || { echo "lib32-gcc-runtime: dangling symlink $(basename "$link")" >&2; exit 1; }
done
echo "lib32-gcc-runtime: staged $(ls "$STAGE/usr/lib32" | tr '\n' ' ')"
