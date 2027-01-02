#!/usr/bin/env bash
# cairomm — C++ wrapper for cairo, 1.12 (the cairomm-1.0 ABI used by the
# gtkmm 3.24 stack). This release still uses autotools; the tarball ships a
# generated configure, so only m4/autoconf-free configure+make is needed.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "cairomm-$CAIROMM_VERSION.tar.xz" \
    "https://download.gnome.org/sources/cairomm/${CAIROMM_VERSION%.*}/cairomm-$CAIROMM_VERSION.tar.xz"
SRC="$(extract_source "cairomm-$CAIROMM_VERSION.tar.xz" "cairomm-$CAIROMM_VERSION")"
cd "$SRC"

DEPS="$WORK/cairomm-deps"
stage_deps_prefix "$DEPS" gcc-runtime zlib libpng pcre2 libffi glib expat pixman \
    xorgproto xtrans libXau libXdmcp libxcb xcb-proto libX11 libXext libXrender \
    libXfixes freetype fontconfig harfbuzz cairo libsigcpp

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --enable-shared \
    --disable-static \
    --disable-documentation

make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libcairomm-1.0.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libcairomm-1.0.so.1 usr/lib/pkgconfig/cairomm-1.0.pc \
         usr/include/cairomm-1.0/cairomm/cairomm.h; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "cairomm: missing $f" >&2; exit 1; }
done
echo "cairomm: staged $CAIROMM_VERSION"
