#!/usr/bin/env bash
# libxml2 — XML parser used by at-spi2-core (and many desktop helpers).
# Meson build with zlib, threads and the standard parser features; docs,
# Python bindings, ICU, debugging shell and readline history are disabled.
# Enabled in ALL_PACKAGES for at-spi2-core and the Firefox/GTK3 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libxml2-$LIBXML2_VERSION.tar.xz" \
    "https://download.gnome.org/sources/libxml2/${LIBXML2_VERSION%.*}/libxml2-$LIBXML2_VERSION.tar.xz"
SRC="$(extract_source "libxml2-$LIBXML2_VERSION.tar.xz" "libxml2-$LIBXML2_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "libxml2: missing build tool $tool"
done
DEPS="$WORK/libxml2-deps"
stage_deps_prefix "$DEPS" zlib

CROSS="$WORK/libxml2-cross.ini"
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

BUILDDIR="$WORK/build-libxml2"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Ddocs=disabled \
    -Dpython=disabled \
    -Dicu=disabled \
    -Ddebugging=disabled \
    -Dhistory=disabled \
    -Dreadline=disabled \
    -Dzlib=enabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxml2.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for tool in xmllint xmlcatalog; do
    if [ -f "$STAGE/usr/bin/$tool" ]; then
        "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/$tool"
    fi
done
for f in usr/lib/libxml2.so.16 usr/include/libxml2/libxml/parser.h \
         usr/lib/pkgconfig/libxml-2.0.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libxml2: missing $f" >&2; exit 1; }
done
echo "libxml2: staged $LIBXML2_VERSION"
