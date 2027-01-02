#!/usr/bin/env bash
# fftw — double-precision FFT library for cava. Generic C codelets only (no
# hand-tuned SIMD/threads/MPI) so the cross configure cannot trip over run
# tests; the small FFTs cava performs do not need the extra speed.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "fftw-$FFTW_VERSION.tar.gz" \
    "https://www.fftw.org/fftw-$FFTW_VERSION.tar.gz"
SRC="$(extract_source "fftw-$FFTW_VERSION.tar.gz" "fftw-$FFTW_VERSION")"
cd "$SRC"

# GCC 16 defaults to C23; build old C sources as C17.
export CFLAGS="$CFLAGS -std=gnu17"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --enable-shared \
    --disable-static \
    --disable-fortran \
    --disable-mpi \
    --disable-threads \
    --disable-openmp \
    --disable-doc

make -j"$JOBS"
make DESTDIR="$STAGE" install

# Keep the library, headers and pkg-config; drop wisdom tools/docs/cmake.
rm -rf "$STAGE/usr/bin" "$STAGE/usr/share" "$STAGE/usr/lib/cmake"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libfftw3.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libfftw3.so.3 usr/include/fftw3.h \
         usr/lib/pkgconfig/fftw3.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "fftw: missing $f" >&2; exit 1; }
done
echo "fftw: staged $FFTW_VERSION"
