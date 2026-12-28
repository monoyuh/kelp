#!/usr/bin/env bash
# libxkbfile — XKB keymap file library needed by xkbcomp and xorg-server.
# Upstream 1.2.0 is meson-only. Staged for the 0.6 X11 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libxkbfile-$LIBXKBFILE_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/libxkbfile-$LIBXKBFILE_VERSION.tar.xz"
SRC="$(extract_source "libxkbfile-$LIBXKBFILE_VERSION.tar.xz" "libxkbfile-$LIBXKBFILE_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "libxkbfile: missing build tool $tool"
done
DEPS_PKGS=(zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb libX11 libXext libXrender libXfixes)
DEPS="$WORK/libxkbfile-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

CROSS="$WORK/libxkbfile-cross.ini"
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

BUILDDIR="$WORK/build-libxkbfile"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxkbfile.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxkbfile.so.1 usr/include/X11/extensions/XKBfile.h usr/lib/pkgconfig/xkbfile.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libxkbfile: missing $f" >&2; exit 1; }
done
echo "libxkbfile: staged $LIBXKBFILE_VERSION"
