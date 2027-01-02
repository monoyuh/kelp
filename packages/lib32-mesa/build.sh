#!/usr/bin/env bash
# lib32-mesa — 32-bit Mesa 26 graphics stack for 32-bit games on AMDGPU/Polaris.
# Mirrors the 64-bit mesa recipe: radeonsi + softpipe GL/EGL/GBM DRI drivers
# and RADV (Vulkan on AMD, ACO only, no LLVM) with the zstd shader cache.
# Everything installs into /usr/lib32; the RADV manifest is
# /usr/share/vulkan/icd.d/radeon_icd.i686.json and points at the 32-bit ICD
# library /usr/lib32/libvulkan_radeon.so.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "mesa-$MESA_VERSION.tar.xz" \
    "https://archive.mesa3d.org/mesa-$MESA_VERSION.tar.xz"
SRC="$(extract_source "mesa-$MESA_VERSION.tar.xz" "mesa-$MESA_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "lib32-mesa: missing build tool $tool"
done
python3 -c 'import mako, yaml, packaging' 2>/dev/null \
    || die "lib32-mesa: python3 needs mako, PyYAML and packaging"

DEPS_PKGS=(xorgproto xtrans xcb-proto
    lib32-zlib lib32-zstd lib32-expat lib32-libelf lib32-libdrm
    lib32-libXau lib32-libXdmcp lib32-libxcb lib32-libX11 lib32-libXext
    lib32-libXfixes lib32-libXxf86vm lib32-libxshmfence)
DEPS="$WORK/lib32-mesa-deps"
stage_deps32 "$DEPS" "${DEPS_PKGS[@]}"

CROSS="$WORK/lib32-mesa-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET32-gcc'
cpp = '$TARGET32-g++'
ar = '$TARGET32-ar'
strip = '$TOOLCHAIN32/bin/$TARGET32-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-I$DEPS/usr/include']
cpp_args = ['-I$DEPS/usr/include']
c_link_args = ['-L$DEPS/usr/lib32', '-Wl,-rpath-link,$DEPS/usr/lib32']
cpp_link_args = ['-L$DEPS/usr/lib32', '-Wl,-rpath-link,$DEPS/usr/lib32']

[properties]
sys_root = '$DEPS'

[host_machine]
system = 'linux'
cpu_family = 'x86'
cpu = 'i686'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-lib32-mesa"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib32 \
    --buildtype=release \
    --default-library=shared \
    -Dplatforms=x11 \
    -Dglx=dri \
    -Dxlib-lease=disabled \
    -Degl=enabled \
    -Dgbm=enabled \
    -Dglvnd=disabled \
    -Dllvm=disabled \
    -Damd-use-llvm=disabled \
    -Dgallium-drivers=radeonsi,softpipe \
    -Dvulkan-drivers=amd \
    -Dshader-cache=enabled \
    -Dshader-cache-max-size=4G \
    -Dtools= \
    -Dgallium-rusticl=false \
    -Dgallium-va=disabled \
    -Dzstd=enabled \
    -Dvalgrind=disabled \
    -Dlibunwind=disabled \
    -Dlmsensors=disabled \
    -Ddisplay-info=disabled \
    -Dexpat=enabled \
    -Dhtml-docs=disabled \
    -Dbuild-tests=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
# drirc.d configuration is architecture-independent and owned by the 64-bit
# mesa package; 32-bit Mesa applications read the shared /usr/share/drirc.d.
rm -rf "$STAGE/usr/share/drirc.d"
# Strip every installed 32-bit ELF shared object (DRI megadrivers are regular
# files plus module symlinks created by install_megadrivers.py).
find "$STAGE$LIBDIR32" -type f \
    \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +

for f in usr/lib32/libGL.so.1 usr/lib32/libEGL.so.1 usr/lib32/libgbm.so.1 \
         "usr/lib32/libgallium-$MESA_VERSION.so" \
         usr/lib32/libvulkan_radeon.so \
         usr/share/vulkan/icd.d/radeon_icd.i686.json \
         usr/lib32/dri/libdril_dri.so usr/lib32/dri/radeonsi_dri.so \
         usr/lib32/dri/swrast_dri.so usr/lib32/dri/kms_swrast_dri.so \
         usr/lib32/gbm/dri_gbm.so \
         usr/include/KHR/khrplatform.h usr/include/GL/gl.h \
         usr/include/GL/glcorearb.h usr/include/GL/glx.h \
         usr/include/GL/internal/dri_interface.h usr/include/EGL/egl.h \
         usr/include/gbm.h \
         usr/lib32/pkgconfig/gl.pc usr/lib32/pkgconfig/glx.pc \
         usr/lib32/pkgconfig/egl.pc usr/lib32/pkgconfig/gbm.pc \
         usr/lib32/pkgconfig/dri.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-mesa: missing $f" >&2; exit 1; }
done
for driver in radeonsi_dri.so swrast_dri.so kms_swrast_dri.so; do
    [ -L "$STAGE$LIBDIR32/dri/$driver" ] \
        || { echo "lib32-mesa: $driver is not a megadriver symlink" >&2; exit 1; }
    [ "$(readlink "$STAGE$LIBDIR32/dri/$driver")" = "libdril_dri.so" ] \
        || { echo "lib32-mesa: $driver does not point at libdril_dri.so" >&2; exit 1; }
done
if [ -e "$STAGE$LIBDIR32/libGLX.so.0" ] || [ -e "$STAGE$LIBDIR32/libvulkan.so.1" ]; then
    echo "lib32-mesa: glvnd/vulkan-loader libraries leaked into Mesa stage" >&2
    exit 1
fi
if find "$STAGE/usr/share" \( -type f -o -type l \) ! -path "$STAGE/usr/share/vulkan/icd.d/radeon_icd.i686.json" \
        -print -quit 2>/dev/null | grep -q .; then
    echo "lib32-mesa: unexpected architecture-independent data in stage" >&2
    find "$STAGE/usr/share" -type f >&2 || true
    exit 1
fi
# 32-bit RADV is discovered through this manifest; its library_path must be
# the staged 32-bit ICD under /usr/lib32.
grep -q '"/usr/lib32/libvulkan_radeon.so"' \
    "$STAGE/usr/share/vulkan/icd.d/radeon_icd.i686.json" \
    || { echo "lib32-mesa: radeon ICD manifest has unexpected library_path" >&2; exit 1; }
find "$STAGE" \( -type f -o -type l \) | sort | sed 's/^/lib32-mesa: /' >&2
echo "lib32-mesa: staged $MESA_VERSION (32-bit radeonsi + RADV)"
