#!/usr/bin/env bash
# pixman — pixel manipulation library required by Xorg today and Cairo later.
# Meson-only upstream build; tests/demos disabled. Staged for the 0.6 X11
# stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "pixman-$PIXMAN_VERSION.tar.xz" \
    "https://www.cairographics.org/releases/pixman-$PIXMAN_VERSION.tar.xz"
SRC="$(extract_source "pixman-$PIXMAN_VERSION.tar.xz" "pixman-$PIXMAN_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "pixman: missing build tool $tool"
done

CROSS="$WORK/pixman-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
ar = '$TARGET-ar'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
pkg-config = 'pkg-config'
[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-pixman"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dtests=disabled \
    -Ddemos=disabled \
    -Dgtk=disabled \
    -Dlibpng=disabled \
    -Dopenmp=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libpixman-1.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libpixman-1.so.0 usr/include/pixman-1/pixman.h usr/lib/pkgconfig/pixman-1.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "pixman: missing $f" >&2; exit 1; }
done
echo "pixman: staged $PIXMAN_VERSION"
