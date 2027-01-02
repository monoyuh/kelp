#!/usr/bin/env bash
# atkmm — C++ bindings for ATK (atkmm-1.6 ABI). Needs glibmm 2.4; ATK comes
# from Kelp's at-spi2-core package. Maintainer mode, docs and tests off.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "atkmm-$ATKMM_VERSION.tar.xz" \
    "https://download.gnome.org/sources/atkmm/${ATKMM_VERSION%.*}/atkmm-$ATKMM_VERSION.tar.xz"
SRC="$(extract_source "atkmm-$ATKMM_VERSION.tar.xz" "atkmm-$ATKMM_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "atkmm: missing build tool $tool"
done

DEPS="$WORK/atkmm-deps"
stage_deps_prefix "$DEPS" gcc-runtime zlib pcre2 libffi glib expat dbus libxml2 \
    xorgproto xtrans libXau libXdmcp libxcb xcb-proto libX11 libXext libXfixes \
    libXi libXtst at-spi2-core libsigcpp glibmm

CROSS="$WORK/atkmm-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
cpp = '$TARGET-g++'
ar = '$TARGET-ar'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-I$DEPS/usr/include']
c_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']
cpp_args = ['-I$DEPS/usr/include']
cpp_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']

[properties]
sys_root = '$DEPS'

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-atkmm"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dmaintainer-mode=false \
    -Dbuild-documentation=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libatkmm-1.6.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libatkmm-1.6.so.1 usr/lib/pkgconfig/atkmm-1.6.pc \
         usr/include/atkmm-1.6/atkmm.h; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "atkmm: missing $f" >&2; exit 1; }
done
echo "atkmm: staged $ATKMM_VERSION"
