#!/usr/bin/env bash
# pango — text layout library for GTK3. Built with GLib/GObject, Cairo
# (pango and pangocairo), FreeType, Fontconfig, HarfBuzz (including
# harfbuzz-gobject) and FriBidi. Introspection, docs, libthai, sysprof and
# installed tests are disabled. Enabled in ALL_PACKAGES after harfbuzz (which is built with
# -Dgobject=enabled for harfbuzz-gobject).
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "pango-$PANGO_VERSION.tar.xz" \
    "https://download.gnome.org/sources/pango/${PANGO_VERSION%.*}/pango-$PANGO_VERSION.tar.xz"
SRC="$(extract_source "pango-$PANGO_VERSION.tar.xz" "pango-$PANGO_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "pango: missing build tool $tool"
done
DEPS="$WORK/pango-deps"
stage_deps_prefix "$DEPS" zlib libpng pcre2 libffi glib expat pixman \
    xorgproto xtrans libXau libXdmcp libxcb xcb-proto libX11 libXext libXrender \
    freetype fontconfig harfbuzz fribidi cairo

CROSS="$WORK/pango-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
cpp = '$TARGET-g++'
ar = '$TARGET-ar'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-I$DEPS/usr/include']
cpp_args = ['-I$DEPS/usr/include']
c_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']
cpp_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']

[properties]
sys_root = '$DEPS'

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-pango"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dintrospection=disabled \
    -Ddocumentation=false \
    -Dman-pages=false \
    -Dbuild-testsuite=false \
    -Dbuild-examples=false \
    -Dlibthai=disabled \
    -Dsysprof=disabled \
    -Dcairo=enabled \
    -Dfreetype=enabled \
    -Dfontconfig=enabled \
    -Dxft=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libpango*.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libpango-1.0.so.0 usr/lib/libpangocairo-1.0.so.0 \
         usr/lib/libpangoft2-1.0.so.0 usr/include/pango-1.0/pango/pango.h \
         usr/lib/pkgconfig/pango.pc usr/lib/pkgconfig/pangocairo.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "pango: missing $f" >&2; exit 1; }
done
echo "pango: staged $PANGO_VERSION"
