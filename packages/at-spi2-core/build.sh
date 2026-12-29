#!/usr/bin/env bash
# at-spi2-core — ATK, atspi, the ATK/D-Bus bridge and the accessibility bus
# launcher. GTK3's X11 backend hard-requires atk-bridge-2.0. Built without
# systemd, SELinux, introspection, docs and the GTK2 bridge module. No bus is
# started unless a GTK3/accessibility application asks for it. Staged for the
# Firefox/GTK stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "at-spi2-core-$AT_SPI2_CORE_VERSION.tar.xz" \
    "https://download.gnome.org/sources/at-spi2-core/${AT_SPI2_CORE_VERSION%.*}/at-spi2-core-$AT_SPI2_CORE_VERSION.tar.xz"
SRC="$(extract_source "at-spi2-core-$AT_SPI2_CORE_VERSION.tar.xz" "at-spi2-core-$AT_SPI2_CORE_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "at-spi2-core: missing build tool $tool"
done
DEPS="$WORK/at-spi2-core-deps"
stage_deps_prefix "$DEPS" zlib pcre2 libffi glib expat dbus libxml2 \
    xorgproto xtrans libXau libXdmcp libxcb xcb-proto libX11 libXext libXfixes \
    libXi libXtst

CROSS="$WORK/at-spi2-core-cross.ini"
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

BUILDDIR="$WORK/build-at-spi2-core"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Datk_only=false \
    -Dintrospection=disabled \
    -Ddocs=false \
    -Dx11=enabled \
    -Duse_systemd=false \
    -Ddefault_bus=dbus-daemon \
    -Ddbus_daemon=/usr/bin/dbus-daemon \
    -Dgtk2_atk_adaptor=false \
    -Ddbus_glib=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f \
    \( -name 'libatk-1.0.so.*' -o -name 'libatspi.so.*' \
       -o -name 'libatk-bridge-2.0.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for tool in at-spi-bus-launcher at-spi2-registryd; do
    f="$STAGE/usr/libexec/$tool"
    [ -x "$f" ] || { echo "at-spi2-core: missing $tool" >&2; exit 1; }
    "$TOOLCHAIN/bin/$TARGET-strip" "$f"
done
for f in usr/lib/libatk-1.0.so.0 usr/lib/libatspi.so.0 \
         usr/lib/libatk-bridge-2.0.so.0 \
         usr/include/atk-1.0/atk/atk.h \
         usr/include/at-spi-2.0/atspi/atspi.h \
         usr/include/at-spi2-atk/2.0/atk-bridge.h \
         usr/lib/pkgconfig/atk.pc usr/lib/pkgconfig/atspi-2.pc \
         usr/lib/pkgconfig/atk-bridge-2.0.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "at-spi2-core: missing $f" >&2; exit 1; }
done
echo "at-spi2-core: staged $AT_SPI2_CORE_VERSION"
