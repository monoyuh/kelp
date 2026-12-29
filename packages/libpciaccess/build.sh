#!/usr/bin/env bash
# libpciaccess — generic PCI access library. Xorg's xf86Pci.h and the fbdev
# driver include pciaccess.h unconditionally, so this is a build and runtime
# dependency of the X11 stack even though Kelp has no libudev/PCI hotplug
# daemon. Meson-only upstream build; zlib-compressed pci.ids support and
# scanpci are disabled. Staged for the 0.6 X11 stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libpciaccess-$LIBPCIACCESS_VERSION.tar.xz" \
    "https://xorg.freedesktop.org/releases/individual/lib/libpciaccess-$LIBPCIACCESS_VERSION.tar.xz"
SRC="$(extract_source "libpciaccess-$LIBPCIACCESS_VERSION.tar.xz" "libpciaccess-$LIBPCIACCESS_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "libpciaccess: missing build tool $tool"
done

CROSS="$WORK/libpciaccess-cross.ini"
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

BUILDDIR="$WORK/build-libpciaccess"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dzlib=disabled \
    -Dinstall-scanpci=false \
    -Dlinux-rom-fallback=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libpciaccess.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libpciaccess.so.0 usr/include/pciaccess.h usr/lib/pkgconfig/pciaccess.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libpciaccess: missing $f" >&2; exit 1; }
done
echo "libpciaccess: staged $LIBPCIACCESS_VERSION"
