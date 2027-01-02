#!/usr/bin/env bash
# lib32-libXfixes — 32-bit X Fixes extension client library.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "libXfixes-6.0.2.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXfixes-6.0.2.tar.xz"
SRC="$(extract_source "libXfixes-6.0.2.tar.xz" "libXfixes-6.0.2")"
cd "$SRC"

# Full pkg-config closure: x11.pc -> xcb.pc -> xau.pc/xdmcp.pc.
stage_deps32 "$WORK/lib32-libXfixes-deps" xorgproto xtrans \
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
find "$STAGE$LIBDIR32" -maxdepth 1 -type f \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libXfixes.so.3 usr/include/X11/extensions/Xfixes.h usr/lib32/pkgconfig/xfixes.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-libXfixes: missing $f" >&2; exit 1; }
done
echo "lib32-libXfixes: staged $LIBXFIXES_VERSION"
