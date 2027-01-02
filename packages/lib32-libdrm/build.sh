#!/usr/bin/env bash
# lib32-libdrm — 32-bit libdrm with AMDGPU support (libdrm_amdgpu) for 32-bit
# Mesa RADV/radeonsi and games.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "libdrm-$LIBDRM_VERSION.tar.xz" \
    "https://dri.freedesktop.org/libdrm/libdrm-$LIBDRM_VERSION.tar.xz"
SRC="$(extract_source "libdrm-$LIBDRM_VERSION.tar.xz" "libdrm-$LIBDRM_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "lib32-libdrm: missing build tool $tool"
done

CROSS="$WORK/lib32-libdrm-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET32-gcc'
ar = '$TARGET32-ar'
strip = '$TOOLCHAIN32/bin/$TARGET32-strip'
pkg-config = 'pkg-config'
[host_machine]
system = 'linux'
cpu_family = 'x86'
cpu = 'i686'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-lib32-libdrm"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib32 \
    --buildtype=release \
    --default-library=shared \
    -Dintel=disabled \
    -Damdgpu=enabled \
    -Dtests=false \
    -Dman-pages=disabled \
    -Dcairo-tests=disabled \
    -Dvalgrind=disabled \
    -Dinstall-test-programs=false \
    -Dudev=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
# amdgpu.ids is architecture-independent data already owned by the 64-bit
# libdrm package; shipping a second copy in lib32-libdrm would collide.
rm -f "$STAGE/usr/share/libdrm/amdgpu.ids"
rmdir "$STAGE/usr/share/libdrm" 2>/dev/null || true
find "$STAGE$LIBDIR32" -maxdepth 1 -type f -name 'libdrm*.so.*' \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libdrm.so.2 usr/lib32/libdrm_amdgpu.so.1 \
         usr/include/xf86drm.h usr/include/xf86drmMode.h \
         usr/include/libdrm/amdgpu.h usr/include/libdrm/amdgpu_drm.h \
         usr/lib32/pkgconfig/libdrm.pc usr/lib32/pkgconfig/libdrm_amdgpu.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-libdrm: missing $f" >&2; exit 1; }
done
echo "lib32-libdrm: staged $LIBDRM_VERSION (AMDGPU enabled)"
