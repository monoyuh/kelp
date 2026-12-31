#!/usr/bin/env bash
# xdg-dbus-proxy — filtered D-Bus proxy used by Flatpak. Built against the
# staged GLib/GIO/gio-unix prefix without tests, man pages or installed tests.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xdg-dbus-proxy-$XDG_DBUS_PROXY_VERSION.tar.xz" \
    "https://github.com/flatpak/xdg-dbus-proxy/releases/download/$XDG_DBUS_PROXY_VERSION/xdg-dbus-proxy-$XDG_DBUS_PROXY_VERSION.tar.xz"
SRC="$(extract_source "xdg-dbus-proxy-$XDG_DBUS_PROXY_VERSION.tar.xz" "xdg-dbus-proxy-$XDG_DBUS_PROXY_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "xdg-dbus-proxy: missing build tool $tool"
done
DEPS="$WORK/xdg-dbus-proxy-deps"
stage_deps_prefix "$DEPS" zlib pcre2 libffi glib

CROSS="$WORK/xdg-dbus-proxy-cross.ini"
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

BUILDDIR="$WORK/build-xdg-dbus-proxy"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dtests=false \
    -Dman=disabled \
    -Dinstalled_tests=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/xdg-dbus-proxy"
[ -x "$STAGE/usr/bin/xdg-dbus-proxy" ] \
    || { echo "xdg-dbus-proxy: missing usr/bin/xdg-dbus-proxy" >&2; exit 1; }
echo "xdg-dbus-proxy: staged $XDG_DBUS_PROXY_VERSION"
