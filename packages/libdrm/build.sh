#!/usr/bin/env bash
# libdrm — DRM/KMS userspace library needed by Xorg's modesetting driver and
# future Mesa/GPU drivers. Meson-only upstream build; tests, man pages and
# udev support are disabled (Kelp has no udev). Staged for the 0.6 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libdrm-$LIBDRM_VERSION.tar.xz" \
    "https://dri.freedesktop.org/libdrm/libdrm-$LIBDRM_VERSION.tar.xz"
SRC="$(extract_source "libdrm-$LIBDRM_VERSION.tar.xz" "libdrm-$LIBDRM_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "libdrm: missing build tool $tool"
done

CROSS="$WORK/libdrm-cross.ini"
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

BUILDDIR="$WORK/build-libdrm"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dintel=disabled \
    -Dtests=false \
    -Dman-pages=disabled \
    -Dcairo-tests=disabled \
    -Dvalgrind=disabled \
    -Dinstall-test-programs=false \
    -Dudev=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libdrm*.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libdrm.so.2 usr/include/xf86drm.h usr/include/xf86drmMode.h usr/lib/pkgconfig/libdrm.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libdrm: missing $f" >&2; exit 1; }
done
echo "libdrm: staged $LIBDRM_VERSION"
