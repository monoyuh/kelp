#!/usr/bin/env bash
# dbus — libdbus-1 and dbus-daemon, needed at runtime by at-spi2-core and
# optional desktop integration. Built with systemd, SELinux, AppArmor,
# libaudit, X11 autolaunch, docs, tools and tests disabled; the base image
# still does not start or require a bus by default. Staged for the Firefox
# chain, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "dbus-$DBUS_VERSION.tar.xz" \
    "https://dbus.freedesktop.org/releases/dbus/dbus-$DBUS_VERSION.tar.xz"
SRC="$(extract_source "dbus-$DBUS_VERSION.tar.xz" "dbus-$DBUS_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "dbus: missing build tool $tool"
done
DEPS="$WORK/dbus-deps"
stage_deps_prefix "$DEPS" expat

CROSS="$WORK/dbus-cross.ini"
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

BUILDDIR="$WORK/build-dbus"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dsystemd=disabled \
    -Dselinux=disabled \
    -Dapparmor=disabled \
    -Dlibaudit=disabled \
    -Dlaunchd=disabled \
    -Dvalgrind=disabled \
    -Dx11_autolaunch=disabled \
    -Dtools=false \
    -Dmodular_tests=disabled \
    -Dinstalled_tests=false \
    -Dintrusive_tests=false \
    -Ddoxygen_docs=disabled \
    -Dducktype_docs=disabled \
    -Dxml_docs=disabled \
    -Dqt_help=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/xml"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libdbus-1.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
[ -f "$STAGE/usr/bin/dbus-daemon" ] \
    && "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/dbus-daemon"
for f in usr/lib/libdbus-1.so.3 usr/include/dbus-1.0/dbus/dbus.h \
         usr/lib/pkgconfig/dbus-1.pc usr/bin/dbus-daemon; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "dbus: missing $f" >&2; exit 1; }
done
echo "dbus: staged $DBUS_VERSION"
