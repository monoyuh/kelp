#!/usr/bin/env bash
# lib32-libXext — 32-bit X11 extension client library (XShm, XShape, ...).
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "libXext-$LIBXEXT_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXext-$LIBXEXT_VERSION.tar.xz"
SRC="$(extract_source "libXext-$LIBXEXT_VERSION.tar.xz" "libXext-$LIBXEXT_VERSION")"
cd "$SRC"

# x11.pc has `Requires.private: xcb`, and xcb.pc has `Requires.private: xau,
# xdmcp`; pkg-config requires every private dependency's .pc to resolve, so
# stage the full closure even though only libX11 is linked.
stage_deps32 "$WORK/lib32-libXext-deps" xorgproto xtrans \
    lib32-libXau lib32-libXdmcp lib32-libxcb lib32-libX11

./configure \
    --host="$TARGET32" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir="$LIBDIR32" \
    --disable-static \
    --disable-specs
make -j"$JOBS"
make DESTDIR="$STAGE" install
rm -f "$STAGE$LIBDIR32"/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE$LIBDIR32" -maxdepth 1 -type f \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libXext.so.6 usr/include/X11/extensions/XShm.h usr/lib32/pkgconfig/xext.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-libXext: missing $f" >&2; exit 1; }
done
echo "lib32-libXext: staged $LIBXEXT_VERSION"
