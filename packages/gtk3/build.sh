#!/usr/bin/env bash
# gtk3 — GTK+ 3.24 X11 toolkit for Firefox and GTK applications. Wayland,
# Broadway, Windows/macOS backends, CUPS/colord print backends, tracker,
# cloudproviders, introspection, docs, demos, examples and tests are disabled.
# The XIM input method is built into libgtk-3 so no immodules directory is
# required. Enabled in ALL_PACKAGES for the Firefox/GTK3 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "gtk+-$GTK3_VERSION.tar.xz" \
    "https://download.gnome.org/sources/gtk+/${GTK3_VERSION%.*}/gtk+-$GTK3_VERSION.tar.xz"
SRC="$(extract_source "gtk+-$GTK3_VERSION.tar.xz" "gtk+-$GTK3_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "gtk3: missing build tool $tool"
done
DEPS="$WORK/gtk3-deps"
stage_deps_prefix "$DEPS" zlib libpng pcre2 libffi glib expat pixman \
    xorgproto xtrans libXau libXdmcp xcb-proto libxcb libX11 libXext libXrender \
    libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi \
    libICE libSM freetype fontconfig harfbuzz fribidi cairo gdk-pixbuf \
    libxml2 dbus libXtst at-spi2-core libepoxy pango \
    libdrm libXxf86vm mesa

# The build host may not ship gdk-pixbuf-pixdata, and the host tool cannot run
# the freshly cross-built Kelp binary. Embed the theme PNGs as plain PNG
# resources; GTK3 loads them through gdk-pixbuf's builtin PNG loader at
# runtime.
python3 - "$SRC/gtk/gen-gtk-gresources-xml.py" <<'PY_PATCH'
import sys

path = sys.argv[1]
text = open(path).read()
needle = " preprocess=\\'to-pixdata\\'"
count = text.count(needle)
assert count == 2, f'gtk3: expected 2 to-pixdata attributes, found {count}'
open(path, 'w').write(text.replace(needle, ''))
PY_PATCH

CROSS="$WORK/gtk3-cross.ini"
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

BUILDDIR="$WORK/build-gtk3"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dx11_backend=true \
    -Dwayland_backend=false \
    -Dbroadway_backend=false \
    -Dwin32_backend=false \
    -Dquartz_backend=false \
    -Dxinerama=yes \
    -Dcloudproviders=false \
    -Dprofiler=false \
    -Dtracker3=false \
    -Dprint_backends=file \
    -Dcolord=no \
    -Dgtk_doc=false \
    -Dman=false \
    -Dintrospection=false \
    -Ddemos=false \
    -Dexamples=false \
    -Dtests=false \
    -Dinstalled_tests=false \
    -Dbuiltin_immodules=backend
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f \
    \( -name 'libgtk-3.so.*' -o -name 'libgdk-3.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
find "$STAGE/usr/lib/gtk-3.0" -type f -name '*.so' 2>/dev/null \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libgtk-3.so.0 usr/lib/libgdk-3.so.0 \
         usr/include/gtk-3.0/gtk/gtk.h usr/lib/pkgconfig/gtk+-3.0.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "gtk3: missing $f" >&2; exit 1; }
done
echo "gtk3: staged $GTK3_VERSION"
