#!/usr/bin/env bash
# vulkan-headers — Khronos Vulkan headers plus the VulkanHeaders CMake config.
# Header-only build dependency for vulkan-loader (Mesa bundles its own Vulkan
# headers for RADV). The 10+ MB registry data is dropped: the loader builds
# its checked-in generated sources and never runs codegen here.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "vulkan-headers-$VULKAN_SDK_VERSION.tar.gz" \
    "https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/vulkan-sdk-$VULKAN_SDK_VERSION.tar.gz"
SRC="$(extract_source "vulkan-headers-$VULKAN_SDK_VERSION.tar.gz" "Vulkan-Headers-vulkan-sdk-$VULKAN_SDK_VERSION")"

for tool in cmake ninja; do
    command -v "$tool" >/dev/null 2>&1 || die "vulkan-headers: missing build tool $tool"
done

TOOLCHAIN_FILE="$WORK/vulkan-headers-toolchain.cmake"
cat > "$TOOLCHAIN_FILE" <<EOF_CMAKE
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_C_COMPILER $TARGET-gcc)
set(CMAKE_CXX_COMPILER $TARGET-g++)
set(CMAKE_AR $TARGET-ar)
set(CMAKE_RANLIB $TARGET-ranlib)
set(CMAKE_STRIP $TOOLCHAIN/bin/$TARGET-strip)
EOF_CMAKE

BUILDDIR="$WORK/build-vulkan-headers"
rm -rf "$BUILDDIR"
cmake -S "$SRC" -B "$BUILDDIR" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_FILE" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DVULKAN_HEADERS_ENABLE_TESTS=OFF \
    -DVULKAN_HEADERS_ENABLE_MODULE=OFF
cmake --build "$BUILDDIR"
DESTDIR="$STAGE" cmake --install "$BUILDDIR"

# Keep the package header-only so runtime filtering empties it and
# build-packages.sh publishes the full stage for build-time consumers.
rm -rf "$STAGE/usr/share/vulkan"

for f in usr/include/vulkan/vulkan.h usr/include/vulkan/vulkan_core.h \
         usr/include/vk_video/vulkan_video_codec_h264std.h \
         usr/share/cmake/VulkanHeaders/VulkanHeadersConfig.cmake; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "vulkan-headers: missing $f" >&2; exit 1; }
done
echo "vulkan-headers: staged $VULKAN_SDK_VERSION"
