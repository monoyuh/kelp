#!/usr/bin/env bash
# libXau — X11 authorization library needed by libxcb/libX11.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libXau-$LIBXAU_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libXau-$LIBXAU_VERSION.tar.xz"
SRC="$(extract_source "libXau-$LIBXAU_VERSION.tar.xz" "libXau-$LIBXAU_VERSION")"
cd "$SRC"

# libXau's configure asks pkg-config for xproto and compiles against the
# protocol headers (Xos.h, Xthreads.h) from xorgproto.
stage_deps_prefix "$WORK/libXau-deps" xorgproto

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
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libXau.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libXau.so.6 usr/include/X11/Xauth.h usr/lib/pkgconfig/xau.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libXau: missing $f" >&2; exit 1; }
done
echo "libXau: staged $LIBXAU_VERSION"
