#!/usr/bin/env bash
# gtkmm — C++ bindings for GTK3 (gtkmm-3.0 ABI), required by pavucontrol 5.
# Links against Kelp's GTK3 (X11 backend), ATK from at-spi2-core and the
# glibmm/cairomm/pangomm/atkmm 2.x bindings. Release tarballs ship generated
# sources, so maintainer mode, docs, demos and tests are all disabled.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "gtkmm-$GTKMM_VERSION.tar.xz" \
    "https://download.gnome.org/sources/gtkmm/${GTKMM_VERSION%.*}/gtkmm-$GTKMM_VERSION.tar.xz"
SRC="$(extract_source "gtkmm-$GTKMM_VERSION.tar.xz" "gtkmm-$GTKMM_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "gtkmm: missing build tool $tool"
done

DEPS="$WORK/gtkmm-deps"
stage_deps_prefix "$DEPS" gcc-runtime zlib libpng pcre2 libffi glib expat pixman \
    xorgproto xtrans libXau libXdmcp libxcb xcb-proto libX11 libXext libXrender \
    libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi \
    libICE libSM freetype fontconfig harfbuzz fribidi cairo gdk-pixbuf \
    libxml2 dbus libXtst at-spi2-core libepoxy pango gtk3 \
    libdrm libXxf86vm mesa libsigcpp glibmm cairomm pangomm atkmm

CROSS="$WORK/gtkmm-cross.ini"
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

BUILDDIR="$WORK/build-gtkmm"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dmaintainer-mode=false \
    -Dbuild-documentation=false \
    -Dbuild-demos=false \
    -Dbuild-tests=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
find "$STAGE/usr/lib" -maxdepth 1 -type f \
    \( -name 'libgtkmm-3.0.so.*' -o -name 'libgdkmm-3.0.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libgtkmm-3.0.so.1 usr/lib/libgdkmm-3.0.so.1 \
         usr/lib/pkgconfig/gtkmm-3.0.pc usr/lib/pkgconfig/gdkmm-3.0.pc \
         usr/include/gtkmm-3.0/gtkmm.h; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "gtkmm: missing $f" >&2; exit 1; }
done
echo "gtkmm: staged $GTKMM_VERSION"
