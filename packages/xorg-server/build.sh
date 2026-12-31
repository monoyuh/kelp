#!/usr/bin/env bash
# xorg-server — X.Org 26.1 Xorg server with glamor, GLX (DRI), DRI2/DRI3 and
# the modesetting driver (libdrm/GBM). Built without udev/systemd/legacy VGA
# BIOS code; keeps fbdevhw, libpciaccess probing and the Xorg core.
# Xvfb/Xnest/Xephyr are disabled. DGA and Xv stay on because xf86-video-fbdev
# includes dgaproc.h and xf86xv.h and uses the server DGA helpers.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xorg-server-$XORG_SERVER_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/xserver/xorg-server-$XORG_SERVER_VERSION.tar.xz"
SRC="$(extract_source "xorg-server-$XORG_SERVER_VERSION.tar.xz" "xorg-server-$XORG_SERVER_VERSION")"

for tool in meson ninja pkg-config awk; do
    command -v "$tool" >/dev/null 2>&1 || die "xorg-server: missing build tool $tool"
done

DEPS_PKGS=(zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng
    freetype fontconfig libX11 libXext libXrender libXfixes libXcursor
    libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM
    libXpm libXft libfontenc harfbuzz imlib2 libXt libXmu xkeyboard-config
    libxkbfile xkbcomp libXfont2 pixman libdrm libelf libxshmfence \
    libXxf86vm mesa libepoxy libxcvt openssl libpciaccess)
DEPS="$WORK/xorg-server-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

CROSS="$WORK/xorg-server-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
ar = '$TARGET-ar'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-I$DEPS/usr/include']
c_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']

[properties]
sys_root = '$DEPS'

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

# Mesa's dri.pc dridriverdir resolves inside the staged dependency prefix when
# cross-compiling, but the installed system keeps DRI drivers in /usr/lib/dri.
# Pin the GLX AIGLX driver path so Xorg does not try to dlopen a build path.
sed -i "s|dri_dep.get_variable(pkgconfig : 'dridriverdir')|'/usr/lib/dri'|" \
    "$SRC/include/meson.build"
grep -q "DRI_DRIVER_PATH', '/usr/lib/dri'" "$SRC/include/meson.build" \
    || die "xorg-server: failed to pin DRI_DRIVER_PATH to /usr/lib/dri"

BUILDDIR="$WORK/build-xorg-server"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --sysconfdir=/etc \
    --localstatedir=/var \
    --buildtype=release \
    --default-library=shared \
    -Dxorg=true \
    -Dglamor=true \
    -Dxephyr=false \
    -Dxnest=false \
    -Dxvfb=false \
    -Dxwin=false \
    -Dxquartz=false \
    -Dglx=true \
    -Dglx_dri=true \
    -Ddri1=false \
    -Ddri2=true \
    -Ddri3=true \
    -Ddrm=true \
    -Dudev=false \
    -Dudev_kms=false \
    -Dpciaccess=true \
    -Dxdmcp=false \
    -Dhal=false \
    -Dsystemd_notify=false \
    -Dsystemd_logind=false \
    -Dxselinux=false \
    -Ddtrace=false \
    -Dsuid_wrapper=false \
    -Dint10=false \
    -Dvgahw=false \
    -Dxf86-input-inputtest=false \
    -Dfallback_input_driver=evdev \
    -Dxv=true \
    -Dxvmc=false \
    -Ddga=true \
    -Dagp=false \
    -Dlinux_apm=false \
    -Dlinux_acpi=false \
    -Dsha1=libcrypto \
    -Ddocs=false \
    -Ddevel-docs=false \
    -Ddocs-pdf=false \
    -Dxkb_dir=/usr/share/X11/xkb \
    -Dxkb_output_dir=/var/lib/xkb \
    -Dxkb_bin_dir=/usr/bin
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

mkdir -p "$STAGE/var/lib/xkb"
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib/xorg/modules" -type f -name '*.so' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/bin/Xorg"
for f in usr/bin/Xorg usr/bin/X usr/lib/xorg/modules/drivers/modesetting_drv.so \
         usr/lib/xorg/modules/libglamoregl.so \
         usr/lib/xorg/modules/extensions/libglx.so \
         usr/lib/xorg/modules/libexa.so \
         usr/include/xorg/xf86.h usr/lib/pkgconfig/xorg-server.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "xorg-server: missing $f" >&2; exit 1; }
done
[ -L "$STAGE/usr/bin/X" ] || { echo "xorg-server: /usr/bin/X is not a symlink" >&2; exit 1; }
libglx="$STAGE/usr/lib/xorg/modules/extensions/libglx.so"
if grep -aFq "$DEPS/usr/lib/dri" "$libglx"; then
    echo "xorg-server: build-time DRI path leaked into libglx.so" >&2
    exit 1
fi
grep -aFq '/usr/lib/dri' "$libglx" \
    || { echo "xorg-server: libglx.so is missing the pinned DRI path" >&2; exit 1; }
echo "xorg-server: staged $XORG_SERVER_VERSION (glamor/GLX/DRI)"
