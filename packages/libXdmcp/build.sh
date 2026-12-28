#!/usr/bin/env bash
# libXdmcp — X Display Manager Control Protocol library used by libxcb/Xorg.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXdmcp-$LIBXDMCP_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXdmcp-$LIBXDMCP_VERSION.tar.xz"
SRC="$(extract_source "libXdmcp-$LIBXDMCP_VERSION.tar.xz" "libXdmcp-$LIBXDMCP_VERSION")"
cd "$SRC"

# libXdmcp's configure asks pkg-config for xproto and compiles against the
# protocol headers from xorgproto.
stage_deps_prefix "$WORK/libXdmcp-deps" xorgproto

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libXdmcp.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libXdmcp.so.6 usr/include/X11/Xdmcp.h usr/lib/pkgconfig/xdmcp.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXdmcp: missing $f" >&2; exit 1; }
done
echo "libXdmcp: staged $LIBXDMCP_VERSION"
