#!/usr/bin/env bash
# libelf — ELF object file access library from elfutils, required by Mesa's
# radeonsi shader loader (ac_rtld). Only libelf is built and installed; the
# demangler, debuginfod, libdw and the command line tools stay out.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "elfutils-$ELFUTILS_VERSION.tar.bz2" \
    "https://sourceware.org/elfutils/ftp/$ELFUTILS_VERSION/elfutils-$ELFUTILS_VERSION.tar.bz2"
SRC="$(extract_source "elfutils-$ELFUTILS_VERSION.tar.bz2" "elfutils-$ELFUTILS_VERSION")"
cd "$SRC"

stage_deps_prefix "$WORK/libelf-deps" zlib

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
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

rm -f "$STAGE"/usr/lib/*.a "$STAGE"/usr/lib/*.la \
      "$STAGE/usr/lib/pkgconfig/libdw.pc"
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" \
       "$STAGE/usr/share/info" "$STAGE/usr/share/locale" \
       "$STAGE/etc/profile.d" "$STAGE/etc/debuginfod" \
       "$STAGE/usr/share/fish"
[ -f "$STAGE/usr/lib/libelf-$ELFUTILS_VERSION.so" ] \
    || { echo "libelf: missing libelf-$ELFUTILS_VERSION.so" >&2; exit 1; }
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libelf*so*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libelf.so.1 usr/lib/libelf.so \
         usr/include/libelf.h usr/include/gelf.h usr/include/nlist.h \
         usr/include/elfutils/elf-knowledge.h usr/lib/pkgconfig/libelf.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libelf: missing $f" >&2; exit 1; }
done
if find "$STAGE" \( -name '*.a' -o -name '*.la' -o -name 'libdw*' \) | grep -q .; then
    echo "libelf: static archives, libtool files or libdw leaked into stage" >&2
    exit 1
fi
echo "libelf: staged $ELFUTILS_VERSION"
