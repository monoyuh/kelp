#!/usr/bin/env bash
# xf86-video-fbdev — Xorg driver for kernels providing /dev/fb0. Useful in
# QEMU/framebuffer fallback before DRM/KMS GPU drivers are enabled.
# Staged for the 0.6 X11 stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xf86-video-fbdev-$XF86_VIDEO_FBDEV_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/driver/xf86-video-fbdev-$XF86_VIDEO_FBDEV_VERSION.tar.xz"
SRC="$(extract_source "xf86-video-fbdev-$XF86_VIDEO_FBDEV_VERSION.tar.xz" "xf86-video-fbdev-$XF86_VIDEO_FBDEV_VERSION")"
cd "$SRC"

DEPS_PKGS=(zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng
    freetype fontconfig libX11 libXext libXrender libXfixes libXcursor
    libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM
    libXpm libXft libfontenc harfbuzz imlib2 libXt libXmu xkeyboard-config
    libxkbfile xkbcomp libXfont2 pixman libdrm libxcvt openssl libpciaccess
    xorg-server)
DEPS="$WORK/xf86-video-fbdev-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --enable-pciaccess \
    --with-xorg-module-dir=/usr/lib/xorg/modules
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/xorg/modules/drivers/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib/xorg/modules/drivers" -type f -name '*.so' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
[ -e "$STAGE/usr/lib/xorg/modules/drivers/fbdev_drv.so" ] \
    || { echo "xf86-video-fbdev: missing fbdev_drv.so" >&2; exit 1; }
[ ! -e "$STAGE/usr/lib/xorg/modules/drivers/fbdev_drv.la" ] \
    || { echo "xf86-video-fbdev: leftover libtool archive" >&2; exit 1; }
echo "xf86-video-fbdev: staged $XF86_VIDEO_FBDEV_VERSION"
