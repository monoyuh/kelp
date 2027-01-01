#!/usr/bin/env bash
# libxkbcommon — XKB keyboard handling library with the X11 support library
# needed by rofi. Wayland, xkbregistry/libxml2, tools, docs and bash
# completion are disabled; the XKB data root is pinned to xkeyboard-config's
# /usr/share/X11/xkb symlink. Opt-in desktop launcher dependency.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xkbcommon-$LIBXKBCOMMON_VERSION.tar.gz" \
    "https://github.com/xkbcommon/libxkbcommon/archive/refs/tags/xkbcommon-$LIBXKBCOMMON_VERSION.tar.gz"
SRC="$(extract_source "xkbcommon-$LIBXKBCOMMON_VERSION.tar.gz" "libxkbcommon-xkbcommon-$LIBXKBCOMMON_VERSION")"

for tool in meson ninja pkg-config bison; do
    command -v "$tool" >/dev/null 2>&1 || die "libxkbcommon: missing build tool $tool"
done
DEPS="$WORK/libxkbcommon-deps"
stage_deps_prefix "$DEPS" xorgproto libXau libXdmcp xcb-proto libxcb

CROSS="$WORK/libxkbcommon-cross.ini"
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

BUILDDIR="$WORK/build-libxkbcommon"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --sysconfdir=/etc \
    --buildtype=release \
    --default-library=shared \
    -Dxkb-config-root=/usr/share/X11/xkb \
    -Denable-x11=true \
    -Denable-xkbregistry=false \
    -Denable-wayland=false \
    -Denable-tools=false \
    -Denable-docs=false \
    -Denable-bash-completion=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" \
    "$STAGE/usr/share/bash-completion"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f \
    \( -name 'libxkbcommon.so.*' -o -name 'libxkbcommon-x11.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxkbcommon.so.0 usr/lib/libxkbcommon-x11.so.0 \
         usr/include/xkbcommon/xkbcommon.h usr/include/xkbcommon/xkbcommon-x11.h \
         usr/lib/pkgconfig/xkbcommon.pc usr/lib/pkgconfig/xkbcommon-x11.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libxkbcommon: missing $f" >&2; exit 1; }
done
echo "libxkbcommon: staged $LIBXKBCOMMON_VERSION"
