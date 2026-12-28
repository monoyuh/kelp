#!/usr/bin/env bash
# xf86-input-evdev — evdev Xorg input driver for keyboards and mice, using
# libevdev + mtdev with no libudev dependency. Installs into
# /usr/lib/xorg/modules/input. Staged for the 0.6 X11 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xf86-input-evdev-$XF86_INPUT_EVDEV_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/driver/xf86-input-evdev-$XF86_INPUT_EVDEV_VERSION.tar.xz"
SRC="$(extract_source "xf86-input-evdev-$XF86_INPUT_EVDEV_VERSION.tar.xz" "xf86-input-evdev-$XF86_INPUT_EVDEV_VERSION")"
cd "$SRC"

DEPS_PKGS=(zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng
    freetype fontconfig libX11 libXext libXrender libXfixes libXcursor
    libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM
    libXpm libXft libfontenc harfbuzz imlib2 libXt libXmu xkeyboard-config
    libxkbfile xkbcomp libXfont2 pixman libdrm libxcvt openssl xorg-server
    libevdev mtdev)
DEPS="$WORK/xf86-input-evdev-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --with-xorg-module-dir=/usr/lib/xorg/modules \
    --with-xorg-conf-dir=/usr/share/X11/xorg.conf.d \
    --with-sdkdir=/usr/include/xorg
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/xorg/modules/input/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib/xorg/modules/input" -type f -name '*.so' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/xorg/modules/input/evdev_drv.so usr/lib/pkgconfig/xorg-evdev.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "xf86-input-evdev: missing $f" >&2; exit 1; }
done
[ ! -e "$STAGE/usr/lib/xorg/modules/input/evdev_drv.la" ] \
    || { echo "xf86-input-evdev: leftover libtool archive" >&2; exit 1; }
echo "xf86-input-evdev: staged $XF86_INPUT_EVDEV_VERSION"
