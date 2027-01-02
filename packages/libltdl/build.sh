#!/usr/bin/env bash
# libltdl — GNU libtool's dynamic module loader, built standalone from the
# libtool release tarball's libltdl/ directory. PulseAudio's Meson build finds
# it with cc.find_library('ltdl') (used by module-ladspa-sink). The release's
# libltdl ships a generated configure and build-aux scripts, so no autoreconf
# is needed.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libtool-$LIBTOOL_VERSION.tar.xz" \
    "https://ftpmirror.gnu.org/libtool/libtool-$LIBTOOL_VERSION.tar.xz"
SRC="$(extract_source "libtool-$LIBTOOL_VERSION.tar.xz" "libtool-$LIBTOOL_VERSION")"
cd "$SRC/libltdl"

# GCC 16 defaults to C23; build old C sources as C17.
export CFLAGS="$CFLAGS -std=gnu17"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --enable-shared \
    --disable-static \
    --enable-ltdl-install

make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/aclocal"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libltdl.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libltdl.so.7 usr/lib/libltdl.so usr/include/ltdl.h; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libltdl: missing $f" >&2; exit 1; }
done
echo "libltdl: staged $LIBTOOL_VERSION"
