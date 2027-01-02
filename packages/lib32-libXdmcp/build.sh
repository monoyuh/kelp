#!/usr/bin/env bash
# lib32-libXdmcp — 32-bit X Display Manager Control Protocol library.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "libXdmcp-$LIBXDMCP_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXdmcp-$LIBXDMCP_VERSION.tar.xz"
SRC="$(extract_source "libXdmcp-$LIBXDMCP_VERSION.tar.xz" "libXdmcp-$LIBXDMCP_VERSION")"
cd "$SRC"

stage_deps32 "$WORK/lib32-libXdmcp-deps" xorgproto

./configure \
    --host="$TARGET32" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir="$LIBDIR32" \
    --disable-static
make -j"$JOBS"
make DESTDIR="$STAGE" install
rm -f "$STAGE$LIBDIR32"/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE$LIBDIR32" -maxdepth 1 -type f -name 'libXdmcp.so.*' \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libXdmcp.so.6 usr/include/X11/Xdmcp.h usr/lib32/pkgconfig/xdmcp.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-libXdmcp: missing $f" >&2; exit 1; }
done
echo "lib32-libXdmcp: staged $LIBXDMCP_VERSION"
