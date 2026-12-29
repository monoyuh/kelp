#!/usr/bin/env bash
# alsa-lib — ALSA userspace library and plugins. Kelp's default audio stack
# is ALSA-only (no PulseAudio/PipeWire), and Firefox/Cubeb plus future mixer
# tools link libasound. Python bindings, resmgr and static archives are off;
# the standard PCM/control/mixer/seq components and plugins are kept.
# Staged for the Firefox/desktop stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "alsa-lib-$ALSA_LIB_VERSION.tar.bz2" \
    "https://www.alsa-project.org/files/pub/lib/alsa-lib-$ALSA_LIB_VERSION.tar.bz2"
SRC="$(extract_source "alsa-lib-$ALSA_LIB_VERSION.tar.bz2" "alsa-lib-$ALSA_LIB_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-python \
    --disable-resmgr \
    --disable-maintainer-mode
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -type f \( -name 'libasound.so.*' -o -name '*.so' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libasound.so.2 usr/include/alsa/asoundlib.h \
         usr/lib/pkgconfig/alsa.pc usr/share/alsa/alsa.conf; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "alsa-lib: missing $f" >&2; exit 1; }
done
echo "alsa-lib: staged $ALSA_LIB_VERSION"
