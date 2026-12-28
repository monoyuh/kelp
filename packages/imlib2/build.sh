#!/usr/bin/env bash
# imlib2 — image loading/drawing library used by underterm. Built with X11,
# PNG, zlib and FreeType only; optional loaders (gif/jpeg/tiff/webp/svg/...)
# are disabled until their library packages exist. Staged for the 0.6 X11
# stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "imlib2-$IMLIB2_VERSION.tar.xz" \
    "https://downloads.sourceforge.net/project/enlightenment/imlib2-src/$IMLIB2_VERSION/imlib2-$IMLIB2_VERSION.tar.xz"
SRC="$(extract_source "imlib2-$IMLIB2_VERSION.tar.xz" "imlib2-$IMLIB2_VERSION")"
cd "$SRC"

DEPS_PKGS=(zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng
    freetype fontconfig libX11 libXext libXrender libXfixes)
for dep in "${DEPS_PKGS[@]}"; do
    [ -d "$WORK/stage/$dep/usr" ] \
        || die "imlib2: $WORK/stage/$dep missing (build $dep first)"
done
DEPS="$WORK/imlib2-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-progs \
    --disable-doc-build \
    --with-x \
    --x-includes="$DEPS/usr/include" \
    --x-libraries="$DEPS/usr/lib" \
    --without-avif \
    --without-gif \
    --without-heif \
    --without-jpeg \
    --without-j2k \
    --without-jxl \
    --without-raw \
    --without-ps \
    --without-svg \
    --without-tiff \
    --without-webp \
    --without-y4m \
    --without-bz2 \
    --without-lzma \
    --without-id3
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libImlib2.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libImlib2.so.1 usr/include/Imlib2.h usr/lib/pkgconfig/imlib2.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "imlib2: missing $f" >&2; exit 1; }
done
echo "imlib2: staged $IMLIB2_VERSION"
