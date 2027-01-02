#!/usr/bin/env bash
# libsndfile — PulseAudio's configure requires sndfile unconditionally. Build
# the shared library with only the built-in PCM formats: external codec libs
# (FLAC/OGG/Vorbis/Opus/MPEG), SQLite and the ALSA examples are disabled so
# the package has no extra Kelp dependencies.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libsndfile-$LIBSNDFILE_VERSION.tar.xz" \
    "https://github.com/libsndfile/libsndfile/releases/download/$LIBSNDFILE_VERSION/libsndfile-$LIBSNDFILE_VERSION.tar.xz"
SRC="$(extract_source "libsndfile-$LIBSNDFILE_VERSION.tar.xz" "libsndfile-$LIBSNDFILE_VERSION")"
cd "$SRC"

# GCC 16 defaults to C23, where bool/true/false are keywords; libsndfile's
# bundled ALAC decoder defines them as an enum, so build it as C17.
export CFLAGS="$CFLAGS -std=gnu17"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --enable-shared \
    --disable-static \
    --disable-external-libs \
    --disable-sqlite \
    --disable-alsa \
    --disable-experimental \
    --disable-full-suite

make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/bin" "$STAGE/usr/share"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libsndfile.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libsndfile.so.1 usr/include/sndfile.h \
         usr/lib/pkgconfig/sndfile.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libsndfile: missing $f" >&2; exit 1; }
done
echo "libsndfile: staged $LIBSNDFILE_VERSION"
