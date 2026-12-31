#!/usr/bin/env bash
# libXxf86vm — XFree86 video mode extension client library. Mesa's GLX
# loader links against it when built without libglvnd.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXxf86vm-$LIBXXF86VM_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXxf86vm-$LIBXXF86VM_VERSION.tar.xz"
SRC="$(extract_source "libXxf86vm-$LIBXXF86VM_VERSION.tar.xz" "libXxf86vm-$LIBXXF86VM_VERSION")"
cd "$SRC"

# configure requires xproto, x11 >= 1.6, xextproto, xext and
# xf86vidmodeproto; all protocol files come from xorgproto.
stage_deps_prefix "$WORK/libXxf86vm-deps" zlib xorgproto xtrans libXau libXdmcp \
    xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-specs
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libXxf86vm.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libXxf86vm.so.1 \
         usr/include/X11/extensions/xf86vmode.h \
         usr/lib/pkgconfig/xxf86vm.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXxf86vm: missing $f" >&2; exit 1; }
done
echo "libXxf86vm: staged $LIBXXF86VM_VERSION"
