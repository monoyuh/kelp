#!/usr/bin/env bash
# gcc-runtime — GCC's target runtime libraries (libstdc++, libgcc_s, libgomp,
# libatomic) for dynamically linked C++ and Rust programs. With a sysrooted
# cross toolchain they may sit in the toolchain or in the sysroot depending on
# GCC's install layout, so search every plausible directory and take the
# first copy of each file. Debug info is stripped and gdb pretty-printers
# (*-gdb.py) are not copied.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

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
            # libstdc++.so.6.0.36-gdb.py matches libstdc++.so*; gdb pretty
            # printers are build-time only and must not ship.
            case "$base" in *.py) continue ;; esac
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
# The toolchain libraries are unstripped (libstdc++.so.6.0.36 carries ~20 MB
# of .debug_*) while versioned targets and symlinks share the same files, so
# strip each real ELF object once with the target strip.
strip="$TOOLCHAIN/bin/$TARGET-strip"
[ -x "$strip" ] || { echo "gcc-runtime: missing $strip" >&2; exit 1; }
for f in "$STAGE/usr/lib"/*; do
    [ -f "$f" ] && [ ! -L "$f" ] || continue
    if [ "$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')" = "7f454c46" ]; then
        "$strip" --strip-unneeded "$f"
    fi
done
# A dangling symlink (target not copied in the same pass) would be useless.
for link in "$STAGE/usr/lib"/*; do
    [ -L "$link" ] || continue
    [ -e "$link" ] || { echo "gcc-runtime: dangling symlink $(basename "$link")" >&2; exit 1; }
done
echo "gcc-runtime: staged $(ls "$STAGE/usr/lib" | tr '\n' ' ')"
