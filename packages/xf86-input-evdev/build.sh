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

# Kelp has no udev/systemd. Upstream guards the udev code with
# HAVE_LIBUDEV and has a plain /dev/input fallback, but 2.11.0's
# configure.ac forgot the action-if-not-found argument and therefore
# aborts when libudev.pc is absent. Patch the generated configure so a
# missing libudev leaves HAVE_LIBUDEV undefined instead of erroring.
python3 - "$SRC/configure" <<'PY_PATCH'
import re
import sys

path = sys.argv[1]
text = open(path).read()
start = text.index('checking for libudev')
end = text.index('\npkg_failed=no\n', start)
block = text[start:end]
patched, count = re.subn(
    r'as_fn_error \$\? ".*?" "\$LINENO" 5',
    ':',
    block,
    flags=re.S,
)
assert count == 2, f'xf86-input-evdev: expected 2 libudev error branches, found {count}'
assert 'as_fn_error' not in patched
open(path, 'w').write(text[:start] + patched + text[end:])
PY_PATCH

DEPS_PKGS=(zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng
    freetype fontconfig libX11 libXext libXrender libXfixes libXcursor
    libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM
    libXpm libXft libfontenc harfbuzz imlib2 libXt libXmu xkeyboard-config
    libxkbfile xkbcomp libXfont2 pixman libdrm libpciaccess libxcvt openssl
    xorg-server libevdev mtdev)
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
