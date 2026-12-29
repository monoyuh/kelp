#!/usr/bin/env bash
# glib — GLib, GObject, GModule and GIO. Built with meson against the staged
# pcre2/libffi/zlib prefix, with introspection, NLS, libmount, SELinux, xattr,
# libelf, sysprof and tests disabled so the browser stack does not pull in a
# whole GNOME build environment. Staged for the Firefox chain, not yet in
# ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "glib-$GLIB_VERSION.tar.xz" \
    "https://download.gnome.org/sources/glib/${GLIB_VERSION%.*}/glib-$GLIB_VERSION.tar.xz"
SRC="$(extract_source "glib-$GLIB_VERSION.tar.xz" "glib-$GLIB_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "glib: missing build tool $tool"
done
DEPS="$WORK/glib-deps"
stage_deps_prefix "$DEPS" zlib pcre2 libffi

CROSS="$WORK/glib-cross.ini"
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

BUILDDIR="$WORK/build-glib"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dintrospection=disabled \
    -Ddocumentation=false \
    -Dtests=false \
    -Dinstalled_tests=false \
    -Dnls=disabled \
    -Dselinux=disabled \
    -Dxattr=false \
    -Dlibmount=disabled \
    -Dlibelf=disabled \
    -Dsysprof=disabled \
    -Ddtrace=disabled \
    -Dsystemtap=disabled \
    -Dman-pages=disabled \
    -Dglib_debug=disabled \
    -Dbsymbolic_functions=true \
    -Dmultiarch=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc" \
    "$STAGE/usr/share/info"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libglib-2.0.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libgobject-2.0.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libgio-2.0.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libgmodule-2.0.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libglib-2.0.so.0 usr/lib/libgobject-2.0.so.0 \
         usr/lib/libgio-2.0.so.0 usr/include/glib-2.0/glib.h \
         usr/lib/pkgconfig/glib-2.0.pc usr/bin/glib-compile-schemas; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "glib: missing $f" >&2; exit 1; }
done
echo "glib: staged $GLIB_VERSION"
