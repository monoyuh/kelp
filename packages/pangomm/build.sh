#!/usr/bin/env bash
# pangomm — C++ bindings for Pango (pangomm-1.4 ABI). Needs glibmm 2.4 and
# cairomm 1.0; pre-generated sources ship in the tarball so maintainer mode is
# off and docs are skipped.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "pangomm-$PANGOMM_VERSION.tar.xz" \
    "https://download.gnome.org/sources/pangomm/${PANGOMM_VERSION%.*}/pangomm-$PANGOMM_VERSION.tar.xz"
SRC="$(extract_source "pangomm-$PANGOMM_VERSION.tar.xz" "pangomm-$PANGOMM_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "pangomm: missing build tool $tool"
done

DEPS="$WORK/pangomm-deps"
stage_deps_prefix "$DEPS" gcc-runtime zlib libpng pcre2 libffi glib expat pixman \
    xorgproto xtrans libXau libXdmcp libxcb xcb-proto libX11 libXext libXrender \
    libXfixes freetype fontconfig harfbuzz fribidi cairo pango libsigcpp glibmm cairomm

CROSS="$WORK/pangomm-cross.ini"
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

BUILDDIR="$WORK/build-pangomm"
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
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libpangomm-1.4.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libpangomm-1.4.so.1 usr/lib/pkgconfig/pangomm-1.4.pc \
         usr/include/pangomm-1.4/pangomm.h; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "pangomm: missing $f" >&2; exit 1; }
done
echo "pangomm: staged $PANGOMM_VERSION"
