#!/usr/bin/env bash
# libxshmfence — shared memory fence library required by Mesa's DRI3/GLX
# loader and Xorg's DRI3 support.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libxshmfence-$LIBXSHMFENCE_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libxshmfence-$LIBXSHMFENCE_VERSION.tar.xz"
SRC="$(extract_source "libxshmfence-$LIBXSHMFENCE_VERSION.tar.xz" "libxshmfence-$LIBXSHMFENCE_VERSION")"
cd "$SRC"

# configure asks pkg-config for xproto (from xorgproto) and compiles using
# the protocol headers.
stage_deps_prefix "$WORK/libxshmfence-deps" xorgproto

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
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxshmfence.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxshmfence.so.1 usr/include/X11/xshmfence.h \
         usr/lib/pkgconfig/xshmfence.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libxshmfence: missing $f" >&2; exit 1; }
done
echo "libxshmfence: staged $LIBXSHMFENCE_VERSION"
