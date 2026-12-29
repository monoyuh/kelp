#!/usr/bin/env bash
# libXtst — XTEST/RECORD client library, required by at-spi2-core's X11
# accessibility bridge. Enabled in ALL_PACKAGES for the Firefox/GTK3 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXtst-$LIBXTST_VERSION.tar.xz" \
    "https://xorg.freedesktop.org/releases/individual/lib/libXtst-$LIBXTST_VERSION.tar.xz"
SRC="$(extract_source "libXtst-$LIBXTST_VERSION.tar.xz" "libXtst-$LIBXTST_VERSION")"
cd "$SRC"

DEPS="$WORK/libXtst-deps"
stage_deps_prefix "$DEPS" xorgproto xtrans libXau libXdmcp libxcb libX11 libXext libXfixes libXi

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-specs \
    --without-xmlto \
    --without-fop \
    --without-xsltproc
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libXtst.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libXtst.so.6 usr/include/X11/extensions/record.h \
         usr/lib/pkgconfig/xtst.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXtst: missing $f" >&2; exit 1; }
done
echo "libXtst: staged $LIBXTST_VERSION"
