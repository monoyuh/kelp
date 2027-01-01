#!/usr/bin/env bash
# cairo — 2D graphics library for GTK3 and the desktop. Meson-only upstream
# build with PNG, zlib, FreeType, Fontconfig, Xlib/Xrender, XCB/XCB-shm and
# GObject (cairo-gobject) backends. xlib-xcb, tee, spectre, symbol lookup,
# tests and docs are disabled; GTK3 uses the Xlib backend while Opt-in rofi
# needs cairo-xcb.pc and cairo-xcb.h. Enabled in ALL_PACKAGES for the
# Firefox/GTK3 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "cairo-$CAIRO_VERSION.tar.xz" \
    "https://cairographics.org/releases/cairo-$CAIRO_VERSION.tar.xz"
SRC="$(extract_source "cairo-$CAIRO_VERSION.tar.xz" "cairo-$CAIRO_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "cairo: missing build tool $tool"
done
DEPS="$WORK/cairo-deps"
stage_deps_prefix "$DEPS" zlib libpng pcre2 libffi glib expat pixman \
    xorgproto xtrans libXau libXdmcp libxcb xcb-proto libX11 libXext libXrender \
    freetype fontconfig

CROSS="$WORK/cairo-cross.ini"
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
ipc_rmid_deferred_release = true

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-cairo"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dpng=enabled \
    -Dzlib=enabled \
    -Dfreetype=enabled \
    -Dfontconfig=enabled \
    -Dxlib=enabled \
    -Dxcb=enabled \
    -Dxlib-xcb=disabled \
    -Dglib=enabled \
    -Dtee=disabled \
    -Dspectre=disabled \
    -Dsymbol-lookup=disabled \
    -Dtests=disabled \
    -Dgtk_doc=false \
    -Dlzo=disabled \
    -Dgtk2-utils=disabled \
    -Ddwrite=disabled \
    -Dquartz=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f \( -name 'libcairo.so.*' -o -name 'libcairo-gobject.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libcairo.so.2 usr/lib/libcairo-gobject.so.2 \
         usr/include/cairo/cairo.h usr/include/cairo/cairo-xcb.h \
         usr/lib/pkgconfig/cairo.pc usr/lib/pkgconfig/cairo-gobject.pc \
         usr/lib/pkgconfig/cairo-xcb.pc usr/lib/pkgconfig/cairo-xcb-shm.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "cairo: missing $f" >&2; exit 1; }
done
echo "cairo: staged $CAIRO_VERSION"
