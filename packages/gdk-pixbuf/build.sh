#!/usr/bin/env bash
# gdk-pixbuf — image loading/rendering library used by GTK3. Only the PNG
# loader is built in; JPEG/TIFF/GIF need libraries that are not in the base
# yet, and XPM/other weak loaders are disabled. Introspection, docs, tests,
# thumbnailer and gio sniffing are disabled. Enabled in ALL_PACKAGES for the Firefox/GTK3 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "gdk-pixbuf-$GDK_PIXBUF_VERSION.tar.xz" \
    "https://download.gnome.org/sources/gdk-pixbuf/${GDK_PIXBUF_VERSION%.*}/gdk-pixbuf-$GDK_PIXBUF_VERSION.tar.xz"
SRC="$(extract_source "gdk-pixbuf-$GDK_PIXBUF_VERSION.tar.xz" "gdk-pixbuf-$GDK_PIXBUF_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "gdk-pixbuf: missing build tool $tool"
done
DEPS="$WORK/gdk-pixbuf-deps"
stage_deps_prefix "$DEPS" zlib libpng pcre2 libffi glib

CROSS="$WORK/gdk-pixbuf-cross.ini"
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

BUILDDIR="$WORK/build-gdk-pixbuf"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dpng=enabled \
    -Dtiff=disabled \
    -Djpeg=disabled \
    -Dgif=disabled \
    -Dothers=disabled \
    -Dglycin=disabled \
    -Dandroid=disabled \
    -Dgio_sniffing=false \
    -Dbuiltin_loaders=png \
    -Dintrospection=disabled \
    -Ddocumentation=false \
    -Dman=false \
    -Dtests=false \
    -Dinstalled_tests=false \
    -Dthumbnailer=disabled \
    -Dlegacy_xpm=disabled \
    -Drelocatable=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libgdk_pixbuf-2.0.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libgdk_pixbuf-2.0.so.0 usr/include/gdk-pixbuf-2.0/gdk-pixbuf/gdk-pixbuf.h \
         usr/lib/pkgconfig/gdk-pixbuf-2.0.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "gdk-pixbuf: missing $f" >&2; exit 1; }
done
echo "gdk-pixbuf: staged $GDK_PIXBUF_VERSION"
