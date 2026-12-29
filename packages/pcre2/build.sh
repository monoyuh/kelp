#!/usr/bin/env bash
# pcre2 — Perl-compatible regular expression library. GLib (and therefore
# GTK3/Firefox) links libpcre2-8. Only the 8-bit library is shipped; the
# 16/32-bit variants are not used by the desktop stack. Staged for the
# Firefox dependency chain, not in ALL_PACKAGES yet.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "pcre2-$PCRE2_VERSION.tar.bz2" \
    "https://github.com/PCRE2Project/pcre2/releases/download/pcre2-$PCRE2_VERSION/pcre2-$PCRE2_VERSION.tar.bz2"
SRC="$(extract_source "pcre2-$PCRE2_VERSION.tar.bz2" "pcre2-$PCRE2_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --enable-jit \
    --enable-pcre2-8 \
    --disable-pcre2-16 \
    --disable-pcre2-32 \
    --disable-pcre2grep-libz \
    --disable-pcre2grep-libbz2
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libpcre2-*.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libpcre2-8.so.0 usr/include/pcre2.h usr/lib/pkgconfig/libpcre2-8.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "pcre2: missing $f" >&2; exit 1; }
done
echo "pcre2: staged $PCRE2_VERSION"
