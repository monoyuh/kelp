#!/usr/bin/env bash
# lib32-libXxf86vm — 32-bit XFree86 video mode extension client library, used
# by Mesa's 32-bit GLX loader and GLX clients.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "libXxf86vm-$LIBXXF86VM_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXxf86vm-$LIBXXF86VM_VERSION.tar.xz"
SRC="$(extract_source "libXxf86vm-$LIBXXF86VM_VERSION.tar.xz" "libXxf86vm-$LIBXXF86VM_VERSION")"
cd "$SRC"

# Full pkg-config closure: x11.pc -> xcb.pc -> xau.pc/xdmcp.pc.
stage_deps32 "$WORK/lib32-libXxf86vm-deps" xorgproto xtrans \
    lib32-libXau lib32-libXdmcp lib32-libxcb lib32-libX11 lib32-libXext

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
find "$STAGE$LIBDIR32" -maxdepth 1 -type f -name 'libXxf86vm.so.*' \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libXxf86vm.so.1 usr/include/X11/extensions/xf86vmode.h \
         usr/lib32/pkgconfig/xxf86vm.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-libXxf86vm: missing $f" >&2; exit 1; }
done
echo "lib32-libXxf86vm: staged $LIBXXF86VM_VERSION"
