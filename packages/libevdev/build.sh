#!/usr/bin/env bash
# libevdev — evdev event device library required by xf86-input-evdev.
# Meson-only upstream; tools, tests and doxygen docs disabled. Staged for
# the 0.6 X11 stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libevdev-$LIBEVDEV_VERSION.tar.xz" \
    "https://www.freedesktop.org/software/libevdev/libevdev-$LIBEVDEV_VERSION.tar.xz"
SRC="$(extract_source "libevdev-$LIBEVDEV_VERSION.tar.xz" "libevdev-$LIBEVDEV_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "libevdev: missing build tool $tool"
done

CROSS="$WORK/libevdev-cross.ini"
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

BUILDDIR="$WORK/build-libevdev"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dtests=disabled \
    -Dtools=disabled \
    -Ddocumentation=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libevdev.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libevdev.so.2 usr/include/libevdev-1.0/libevdev/libevdev.h usr/lib/pkgconfig/libevdev.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libevdev: missing $f" >&2; exit 1; }
done
echo "libevdev: staged $LIBEVDEV_VERSION"
