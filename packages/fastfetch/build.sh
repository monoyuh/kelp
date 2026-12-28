#!/usr/bin/env bash
# fastfetch — fast system information tool. Optional package (not part of
# the minimal base); built minimal with every optional library detector
# disabled so it only needs glibc, plus a default Kelp logo/config in
# /etc/skel and /root.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "fastfetch-$FASTFETCH_VERSION.tar.gz" \
    "https://github.com/fastfetch-cli/fastfetch/archive/refs/tags/$FASTFETCH_VERSION.tar.gz"
SRC="$(extract_source "fastfetch-$FASTFETCH_VERSION.tar.gz" "fastfetch-$FASTFETCH_VERSION")"

for tool in cmake ninja; do
    command -v "$tool" >/dev/null 2>&1 || die "fastfetch: missing build tool $tool"
done

TOOLCHAIN_FILE="$WORK/fastfetch-toolchain.cmake"
cat > "$TOOLCHAIN_FILE" <<EOF_CMAKE
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_C_COMPILER $TARGET-gcc)
set(CMAKE_AR $TARGET-ar)
set(CMAKE_RANLIB $TARGET-ranlib)
set(CMAKE_STRIP $TOOLCHAIN/bin/$TARGET-strip)
EOF_CMAKE

BUILDDIR="$WORK/build-fastfetch"
rm -rf "$BUILDDIR"
cmake -S "$SRC" -B "$BUILDDIR" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_FILE" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DSET_TWEAK=OFF \
    -DBUILD_FLASHFETCH=OFF \
    -DBUILD_TESTS=OFF \
    -DENABLE_LTO=OFF \
    -DENABLE_VULKAN=OFF \
    -DENABLE_WAYLAND=OFF \
    -DENABLE_XCB_RANDR=OFF \
    -DENABLE_XRANDR=OFF \
    -DENABLE_DRM=OFF \
    -DENABLE_VADRM=OFF \
    -DENABLE_VAX11=OFF \
    -DENABLE_VDPAU=OFF \
    -DENABLE_GIO=OFF \
    -DENABLE_DCONF=OFF \
    -DENABLE_EET=OFF \
    -DENABLE_DBUS=OFF \
    -DENABLE_SQLITE3=OFF \
    -DENABLE_RPM=OFF \
    -DENABLE_EGL=OFF \
    -DENABLE_GLX=OFF \
    -DENABLE_OPENCL=OFF \
    -DENABLE_FREETYPE=OFF \
    -DENABLE_ELF=OFF \
    -DENABLE_ZLIB=OFF \
    -DENABLE_LUA=OFF \
    -DENABLE_LIBZFS=OFF \
    -DENABLE_IMAGE_LOGO=OFF
cmake --build "$BUILDDIR"
DESTDIR="$STAGE" cmake --install "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/bin/fastfetch"
[ -x "$STAGE/usr/bin/fastfetch" ] || { echo "fastfetch: missing binary" >&2; exit 1; }

# Default Kelp logo and riced config.
mkdir -p "$STAGE/usr/share/kelp/fastfetch"
cp -a "$ROOT/packages/fastfetch/files/." "$STAGE/"
chmod 0644 "$STAGE/usr/share/kelp/fastfetch/kelp.txt"
chmod 0644 "$STAGE/etc/skel/.config/fastfetch/config.jsonc"
mkdir -p "$STAGE/root/.config/fastfetch"
cp -a "$STAGE/etc/skel/.config/fastfetch/config.jsonc" "$STAGE/root/.config/fastfetch/config.jsonc"
chmod 0644 "$STAGE/root/.config/fastfetch/config.jsonc"
echo "fastfetch: staged $FASTFETCH_VERSION"
