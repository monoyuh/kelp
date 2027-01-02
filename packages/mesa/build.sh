#!/usr/bin/env bash
# mesa — Mesa 26 graphics stack for AMDGPU/Polaris and software fallback.
# Built without LLVM and without libglvnd: radeonsi uses ACO for shader
# compilation, softpipe provides the no-LLVM software fallback, and Mesa
# installs its own libGL.so.1/libEGL.so.1/libgbm.so.1 plus the
# radeonsi/swrast DRI megadrivers. RADV (Vulkan on AMD GPU) is built with
# ACO only (no LLVM) and installs libvulkan_radeon.so plus the x86_64 ICD
# manifest; zstd compresses the on-disk shader cache (4 GiB cap).
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "mesa-$MESA_VERSION.tar.xz" \
    "https://archive.mesa3d.org/mesa-$MESA_VERSION.tar.xz"
SRC="$(extract_source "mesa-$MESA_VERSION.tar.xz" "mesa-$MESA_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "mesa: missing build tool $tool"
done
python3 -c 'import mako, yaml, packaging' 2>/dev/null \
    || die "mesa: python3 needs mako, PyYAML and packaging"

DEPS_PKGS=(zlib zstd expat xorgproto xtrans libXau libXdmcp xcb-proto libxcb
    libX11 libXext libXfixes libXxf86vm libxshmfence libdrm libelf)
DEPS="$WORK/mesa-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

CROSS="$WORK/mesa-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
cpp = '$TARGET-g++'
ar = '$TARGET-ar'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-I$DEPS/usr/include']
cpp_args = ['-I$DEPS/usr/include']
c_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']
cpp_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']

[properties]
sys_root = '$DEPS'

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-mesa"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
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
# Strip every installed ELF shared object; DRI drivers are installed by
# install_megadrivers.py as libdril_dri.so plus module symlinks.
find "$STAGE/usr/lib" -type f \
    \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +

for f in usr/lib/libGL.so.1 usr/lib/libEGL.so.1 usr/lib/libgbm.so.1 \
         "usr/lib/libgallium-$MESA_VERSION.so" \
         usr/lib/libvulkan_radeon.so \
         usr/share/vulkan/icd.d/radeon_icd.x86_64.json \
         usr/lib/dri/libdril_dri.so usr/lib/dri/radeonsi_dri.so \
         usr/lib/dri/swrast_dri.so usr/lib/dri/kms_swrast_dri.so \
         usr/lib/gbm/dri_gbm.so \
         usr/include/KHR/khrplatform.h usr/include/GL/gl.h \
         usr/include/GL/glcorearb.h usr/include/GL/glx.h \
         usr/include/GL/internal/dri_interface.h usr/include/EGL/egl.h \
         usr/include/gbm.h \
         usr/lib/pkgconfig/gl.pc usr/lib/pkgconfig/glx.pc \
         usr/lib/pkgconfig/egl.pc usr/lib/pkgconfig/gbm.pc \
         usr/lib/pkgconfig/dri.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "mesa: missing $f" >&2; exit 1; }
done
for driver in radeonsi_dri.so swrast_dri.so kms_swrast_dri.so; do
    [ -L "$STAGE/usr/lib/dri/$driver" ] \
        || { echo "mesa: $driver is not a megadriver symlink" >&2; exit 1; }
    [ "$(readlink "$STAGE/usr/lib/dri/$driver")" = "libdril_dri.so" ] \
        || { echo "mesa: $driver does not point at libdril_dri.so" >&2; exit 1; }
done
if [ -e "$STAGE/usr/lib/libGLX.so.0" ]; then
    echo "mesa: unexpected libGLX.so.0 with glvnd disabled" >&2
    exit 1
fi
# The loader finds RADV through this manifest; it must point at the staged
# ICD library path (prefix /usr, libdir lib).
grep -q '"/usr/lib/libvulkan_radeon.so"' \
    "$STAGE/usr/share/vulkan/icd.d/radeon_icd.x86_64.json" \
    || { echo "mesa: radeon ICD manifest has unexpected library_path" >&2; exit 1; }
find "$STAGE" \( -type f -o -type l \) | sort | sed 's/^/mesa: /' >&2
echo "mesa: staged $MESA_VERSION"
