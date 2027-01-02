#!/usr/bin/env bash
# lib32-vulkan-loader — 32-bit Khronos Vulkan loader (libvulkan.so.1 in
# /usr/lib32). Built like the 64-bit vulkan-loader for X11 with XCB and Xlib
# WSI. The 32-bit loader scans /usr/share/vulkan/icd.d and loads the 32-bit
# RADV manifest (radeon_icd.i686.json) installed by lib32-mesa.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "vulkan-loader-$VULKAN_SDK_VERSION.tar.gz" \
    "https://github.com/KhronosGroup/Vulkan-Loader/archive/refs/tags/vulkan-sdk-$VULKAN_SDK_VERSION.tar.gz"
SRC="$(extract_source "vulkan-loader-$VULKAN_SDK_VERSION.tar.gz" "Vulkan-Loader-vulkan-sdk-$VULKAN_SDK_VERSION")"

for tool in cmake ninja pkg-config python3; do
    command -v "$tool" >/dev/null 2>&1 || die "lib32-vulkan-loader: missing build tool $tool"
done

DEPS_PKGS=(vulkan-headers xorgproto xtrans xcb-proto lib32-libXau
    lib32-libXdmcp lib32-libxcb lib32-libX11 lib32-libXext
    lib32-libXfixes)
DEPS="$WORK/lib32-vulkan-loader-deps"
stage_deps32 "$DEPS" "${DEPS_PKGS[@]}"

# pkgconf prints literal .pc values (e.g. `includedir=/usr/include`) for
# `--variable`, even with PKG_CONFIG_SYSROOT_DIR set. Vulkan-Loader passes
# pkg_get_variable(xcb includedir) straight into target_include_directories,
# so the raw value would add the host's /usr/include ahead of the i686
# sysroot's glibc headers. Wrap pkg-config so --variable results that are
# absolute paths get the staging root prefix.
PKG_CONFIG_REAL="$(command -v pkg-config)"
PKG_CONFIG_WRAPPER="$WORK/lib32-vulkan-loader-pkg-config"
cat > "$PKG_CONFIG_WRAPPER" <<EOF_PKG
#!/bin/sh
out=\$("$PKG_CONFIG_REAL" "\$@") || exit \$?
want_var=0
for arg in "\$@"; do
    case "\$arg" in
        --variable=*) want_var=1 ;;
    esac
done
if [ "\$want_var" -eq 1 ] && [ -n "\${PKG_CONFIG_SYSROOT_DIR:-}" ]; then
    case "\$out" in
        "\$PKG_CONFIG_SYSROOT_DIR"/*) ;;
        /*) out="\$PKG_CONFIG_SYSROOT_DIR\$out" ;;
    esac
fi
printf '%s\n' "\$out"
EOF_PKG
chmod +x "$PKG_CONFIG_WRAPPER"

TOOLCHAIN_FILE="$WORK/lib32-vulkan-loader-toolchain.cmake"
cat > "$TOOLCHAIN_FILE" <<EOF_CMAKE
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR i686)
set(CMAKE_C_COMPILER $TARGET32-gcc)
set(CMAKE_AR $TARGET32-ar)
set(CMAKE_RANLIB $TARGET32-ranlib)
set(CMAKE_STRIP $TOOLCHAIN32/bin/$TARGET32-strip)
set(CMAKE_LIBRARY_ARCHITECTURE i386-linux-gnu)
EOF_CMAKE

# Same-arch cross build: CMake generates the GAS entrypoint helpers from
# `asm_offset.c -S` instead of executing a target binary on the build host.
BUILDDIR="$WORK/build-lib32-vulkan-loader"
rm -rf "$BUILDDIR"
cmake -S "$SRC" -B "$BUILDDIR" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_FILE" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_INSTALL_LIBDIR=lib32 \
    -DPKG_CONFIG_EXECUTABLE="$PKG_CONFIG_WRAPPER" \
    -DCMAKE_PREFIX_PATH="$DEPS/usr" \
    -DCMAKE_LIBRARY_PATH="$DEPS/usr/lib32" \
    -DCMAKE_INCLUDE_PATH="$DEPS/usr/include" \
    -DCMAKE_C_FLAGS="-I$DEPS/usr/include" \
    -DCMAKE_SHARED_LINKER_FLAGS="-L$DEPS/usr/lib32 -Wl,-rpath-link,$DEPS/usr/lib32" \
    -DCMAKE_EXE_LINKER_FLAGS="-L$DEPS/usr/lib32 -Wl,-rpath-link,$DEPS/usr/lib32" \
    -DBUILD_TESTS=OFF \
    -DBUILD_WSI_XCB_SUPPORT=ON \
    -DBUILD_WSI_XLIB_SUPPORT=ON \
    -DBUILD_WSI_XLIB_XRANDR_SUPPORT=OFF \
    -DBUILD_WSI_WAYLAND_SUPPORT=OFF \
    -DBUILD_WSI_DIRECTFB_SUPPORT=OFF \
    -DLOADER_CODEGEN=OFF \
    -DLOADER_ENABLE_ADDRESS_SANITIZER=OFF \
    -DLOADER_ENABLE_THREAD_SANITIZER=OFF
cmake --build "$BUILDDIR"
DESTDIR="$STAGE" cmake --install "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
for so in "$STAGE$LIBDIR32"/libvulkan.so.*; do
    [ -f "$so" ] && [ ! -L "$so" ] || continue
    "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded "$so"
done
# Vulkan-Loader's project VERSION omits the SDK tag's trailing .0
# (tag vulkan-sdk-$VULKAN_SDK_VERSION builds libvulkan.so.1.4.370), so
# resolve the SONAME symlink instead of hard-coding the file name.
full_so="$STAGE/usr/lib32/$(basename "$(readlink -f "$STAGE/usr/lib32/libvulkan.so.1")")"
for f in usr/lib32/libvulkan.so usr/lib32/libvulkan.so.1 \
         usr/lib32/pkgconfig/vulkan.pc \
         usr/lib32/cmake/VulkanLoader/VulkanLoaderConfig.cmake; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-vulkan-loader: missing $f" >&2; exit 1; }
done
[ -f "$full_so" ] \
    || { echo "lib32-vulkan-loader: libvulkan.so.1 does not resolve to a real library" >&2; exit 1; }
case "$(basename "$full_so")" in
    libvulkan.so.1.*) ;;
    *) echo "lib32-vulkan-loader: unexpected libvulkan SONAME target $(basename "$full_so")" >&2; exit 1 ;;
esac
if find "$STAGE" -path '*vulkan/icd.d*' -print -quit | grep -q .; then
    echo "lib32-vulkan-loader: ICD manifests belong to Mesa packages, not the loader" >&2
    exit 1
fi
echo "lib32-vulkan-loader: staged $VULKAN_SDK_VERSION (32-bit, XCB + Xlib WSI)"
