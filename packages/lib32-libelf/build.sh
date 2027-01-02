#!/usr/bin/env bash
# lib32-libelf — 32-bit elfutils libelf, needed by Mesa's 32-bit RADV and
# radeonsi shader loader.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "elfutils-$ELFUTILS_VERSION.tar.bz2" \
    "https://sourceware.org/elfutils/ftp/$ELFUTILS_VERSION/elfutils-$ELFUTILS_VERSION.tar.bz2"
SRC="$(extract_source "elfutils-$ELFUTILS_VERSION.tar.bz2" "elfutils-$ELFUTILS_VERSION")"
cd "$SRC"

stage_deps32 "$WORK/lib32-libelf-deps" lib32-zlib

./configure \
    --host="$TARGET32" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir="$LIBDIR32" \
    --disable-debuginfod \
    --disable-libdebuginfod \
    --disable-demangler \
    --disable-nls \
    --disable-werror \
    --without-zstd \
    --without-bzlib \
    --without-lzma \
    --without-valgrind
make -j"$JOBS" -C lib
make -j"$JOBS" -C libelf
make -C libelf DESTDIR="$STAGE" install
make -C config DESTDIR="$STAGE" install

rm -f "$STAGE$LIBDIR32"/*.a "$STAGE$LIBDIR32"/*.la \
      "$STAGE$LIBDIR32/pkgconfig/libdw.pc"
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" \
       "$STAGE/usr/share/info" "$STAGE/usr/share/locale" \
       "$STAGE/etc/profile.d" "$STAGE/etc/debuginfod" \
       "$STAGE/usr/share/fish"
[ -f "$STAGE/usr/lib32/libelf-$ELFUTILS_VERSION.so" ] \
    || { echo "lib32-libelf: missing libelf-$ELFUTILS_VERSION.so" >&2; exit 1; }
find "$STAGE$LIBDIR32" -maxdepth 1 -type f -name 'libelf*so*' \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libelf.so.1 usr/lib32/libelf.so \
         usr/include/libelf.h usr/include/gelf.h usr/include/nlist.h \
         usr/include/elfutils/elf-knowledge.h usr/lib32/pkgconfig/libelf.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-libelf: missing $f" >&2; exit 1; }
done
if find "$STAGE" \( -name '*.a' -o -name '*.la' -o -name 'libdw*' \) | grep -q .; then
    echo "lib32-libelf: static archives, libtool files or libdw leaked into stage" >&2
    exit 1
fi
echo "lib32-libelf: staged $ELFUTILS_VERSION"
