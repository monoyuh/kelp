#!/usr/bin/env bash
# vulkan-loader — Khronos Vulkan loader (libvulkan.so.1). Built for X11 with
# XCB and Xlib WSI; Wayland, DirectFB, Xlib-Xrandr display acquisition and
# the loader's tests are disabled. The loader discovers ICDs from
# /usr/share/vulkan/icd.d, where Mesa installs radeon_icd.x86_64.json.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "vulkan-loader-$VULKAN_SDK_VERSION.tar.gz" \
    "https://github.com/KhronosGroup/Vulkan-Loader/archive/refs/tags/vulkan-sdk-$VULKAN_SDK_VERSION.tar.gz"
SRC="$(extract_source "vulkan-loader-$VULKAN_SDK_VERSION.tar.gz" "Vulkan-Loader-vulkan-sdk-$VULKAN_SDK_VERSION")"

for tool in cmake ninja pkg-config python3; do
    command -v "$tool" >/dev/null 2>&1 || die "vulkan-loader: missing build tool $tool"
done

# The loader only uses xcb.pc/x11.pc for headers (WSI platform defines); it
# does not link libX11 or libxcb, so those stay build-time dependencies.
DEPS_PKGS=(vulkan-headers xorgproto xtrans libXau libXdmcp libxcb libX11)
DEPS="$WORK/vulkan-loader-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

TOOLCHAIN_FILE="$WORK/vulkan-loader-toolchain.cmake"
cat > "$TOOLCHAIN_FILE" <<EOF_CMAKE
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_C_COMPILER $TARGET-gcc)
set(CMAKE_AR $TARGET-ar)
set(CMAKE_RANLIB $TARGET-ranlib)
set(CMAKE_STRIP $TOOLCHAIN/bin/$TARGET-strip)
EOF_CMAKE

# The loader is a same-arch cross build: CMake cross mode makes it generate
# the GAS entrypoint helpers from `asm_offset.c -S` via parse_asm_values.py
# instead of executing a target binary on the build host.
BUILDDIR="$WORK/build-vulkan-loader"
rm -rf "$BUILDDIR"
cmake -S "$SRC" -B "$BUILDDIR" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_FILE" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_PREFIX_PATH="$DEPS/usr" \
    -DCMAKE_C_FLAGS="-I$DEPS/usr/include" \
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
for so in "$STAGE"/usr/lib/libvulkan.so.*; do
    [ -f "$so" ] && [ ! -L "$so" ] || continue
    "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$so"
done
# Vulkan-Loader's project VERSION omits the SDK tag's trailing .0
# (tag vulkan-sdk-$VULKAN_SDK_VERSION builds libvulkan.so.1.4.370), so
# resolve the SONAME symlink instead of hard-coding the file name.
full_so="$STAGE/usr/lib/$(basename "$(readlink -f "$STAGE/usr/lib/libvulkan.so.1")")"
for f in usr/lib/libvulkan.so usr/lib/libvulkan.so.1 \
         usr/lib/pkgconfig/vulkan.pc \
         usr/lib/cmake/VulkanLoader/VulkanLoaderConfig.cmake; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "vulkan-loader: missing $f" >&2; exit 1; }
done
[ -f "$full_so" ] \
    || { echo "vulkan-loader: libvulkan.so.1 does not resolve to a real library" >&2; exit 1; }
case "$(basename "$full_so")" in
    libvulkan.so.1.*) ;;
    *) echo "vulkan-loader: unexpected libvulkan SONAME target $(basename "$full_so")" >&2; exit 1 ;;
esac
echo "vulkan-loader: staged $VULKAN_SDK_VERSION (XCB + Xlib WSI)"
