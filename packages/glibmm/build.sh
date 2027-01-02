#!/usr/bin/env bash
# glibmm — C++ bindings for GLib and GIO (2.4 ABI, last of the gtkmm3 line).
# gtkmm 3.24 needs the glibmm-2.4 API; release tarballs contain the generated
# sources, so maintainer mode stays off. Documentation and examples are not
# built; glibmm 2.66 marks its tests as build_by_default unconditionally, so
# flip that single flag to keep them out of the build (they are never installed).
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "glibmm-$GLIBMM_VERSION.tar.xz" \
    "https://download.gnome.org/sources/glibmm/${GLIBMM_VERSION%.*}/glibmm-$GLIBMM_VERSION.tar.xz"
SRC="$(extract_source "glibmm-$GLIBMM_VERSION.tar.xz" "glibmm-$GLIBMM_VERSION")"

# GLib 2.90 declares these class typedefs via G_DECLARE_FINAL_TYPE. Include
# those C headers directly and remove the duplicate aliases from glibmm 2.66.
sed -i \
    -e '/using GDBusActionGroupClass = struct _GDBusActionGroupClass;/i #include <gio/gdbusactiongroup.h>' \
    -e '/using GDBusActionGroupClass = struct _GDBusActionGroupClass;/d' \
    "$SRC/untracked/gio/giomm/dbusactiongroup.h"
sed -i \
    -e '/using GEmblemClass = struct _GEmblemClass;/i #include <gio/gemblem.h>' \
    -e '/using GEmblemClass = struct _GEmblemClass;/d' \
    "$SRC/untracked/gio/giomm/emblem.h"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "glibmm: missing build tool $tool"
done

DEPS="$WORK/glibmm-deps"
stage_deps_prefix "$DEPS" gcc-runtime zlib pcre2 libffi glib libsigcpp

sed -i 's/build_by_default: true,/build_by_default: false,/' "$SRC/tests/meson.build"

CROSS="$WORK/glibmm-cross.ini"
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

BUILDDIR="$WORK/build-glibmm"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dmaintainer-mode=false \
    -Dbuild-documentation=false \
    -Dbuild-examples=false \
    -Ddebug-refcounting=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f \
    \( -name 'libglibmm-2.4.so.*' -o -name 'libgiomm-2.4.so.*' \
       -o -name 'libglibmm_generate_extra_defs-2.4.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libglibmm-2.4.so.1 usr/lib/libgiomm-2.4.so.1 \
         usr/lib/pkgconfig/glibmm-2.4.pc usr/lib/pkgconfig/giomm-2.4.pc \
         usr/include/glibmm-2.4/glibmm.h; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "glibmm: missing $f" >&2; exit 1; }
done
echo "glibmm: staged $GLIBMM_VERSION"
