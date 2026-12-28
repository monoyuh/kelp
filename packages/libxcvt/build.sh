#!/usr/bin/env bash
# libxcvt — VESA CVT modeline library required by xorg-server 26.x.
# Meson-only upstream; staged for the 0.6 X11 stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libxcvt-$LIBXCVT_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libxcvt-$LIBXCVT_VERSION.tar.xz"
SRC="$(extract_source "libxcvt-$LIBXCVT_VERSION.tar.xz" "libxcvt-$LIBXCVT_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "libxcvt: missing build tool $tool"
done

CROSS="$WORK/libxcvt-cross.ini"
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

BUILDDIR="$WORK/build-libxcvt"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxcvt.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxcvt.so.0 usr/include/libxcvt/libxcvt.h usr/lib/pkgconfig/libxcvt.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libxcvt: missing $f" >&2; exit 1; }
done
echo "libxcvt: staged $LIBXCVT_VERSION"
