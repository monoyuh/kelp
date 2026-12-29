#!/usr/bin/env bash
# libepoxy — OpenGL function dispatch library required by GTK3. Built with
# X11 and GLX enabled (GTK3's X11 backend includes <epoxy/glx.h> and calls the
# epoxy GLX helpers) and EGL disabled because Kelp has no Mesa/EGL userspace
# yet. libepoxy does not link against libGL at build time; it loads GL at
# runtime with dlopen and GTK3 falls back to software rendering. Tests and
# docs are off. Enabled in ALL_PACKAGES for the Firefox/GTK3 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libepoxy-$LIBEPOXY_VERSION.tar.xz" \
    "https://download.gnome.org/sources/libepoxy/1.5/libepoxy-$LIBEPOXY_VERSION.tar.xz"
SRC="$(extract_source "libepoxy-$LIBEPOXY_VERSION.tar.xz" "libepoxy-$LIBEPOXY_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "libepoxy: missing build tool $tool"
done
DEPS="$WORK/libepoxy-deps"
stage_deps_prefix "$DEPS" xorgproto xtrans libXau libXdmcp libxcb xcb-proto libX11 libXext

CROSS="$WORK/libepoxy-cross.ini"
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

BUILDDIR="$WORK/build-libepoxy"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Ddocs=false \
    -Dglx=yes \
    -Degl=no \
    -Dx11=true \
    -Dtests=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libepoxy.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libepoxy.so.0 usr/include/epoxy/gl.h \
         usr/include/epoxy/glx.h usr/include/epoxy/glx_generated.h \
         usr/lib/pkgconfig/epoxy.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libepoxy: missing $f" >&2; exit 1; }
done
echo "libepoxy: staged $LIBEPOXY_VERSION"
