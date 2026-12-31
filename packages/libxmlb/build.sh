#!/usr/bin/env bash
# libxmlb — compressed XML database library used by AppStream. Built with
# LZMA and zstd decompression, the xb-tool CLI and gio-unix support from
# GLib; gtk-doc, introspection, tests and stemming are disabled.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libxmlb-$LIBXMLB_VERSION.tar.xz" \
    "https://github.com/hughsie/libxmlb/releases/download/$LIBXMLB_VERSION/libxmlb-$LIBXMLB_VERSION.tar.xz"
SRC="$(extract_source "libxmlb-$LIBXMLB_VERSION.tar.xz" "libxmlb-$LIBXMLB_VERSION")"

for tool in meson ninja pkg-config python3; do
    command -v "$tool" >/dev/null 2>&1 || die "libxmlb: missing build tool $tool"
done
DEPS="$WORK/libxmlb-deps"
stage_deps_prefix "$DEPS" zlib pcre2 libffi glib xz zstd

CROSS="$WORK/libxmlb-cross.ini"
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

BUILDDIR="$WORK/build-libxmlb"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dgtkdoc=false \
    -Dintrospection=false \
    -Dtests=false \
    -Dstemmer=false \
    -Dcli=true \
    -Dlzma=enabled \
    -Dzstd=enabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxmlb.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/xb-tool"
for f in usr/lib/libxmlb.so.2 usr/include/libxmlb-2/xmlb.h \
         usr/include/libxmlb-2/libxmlb/xb-node.h \
         usr/lib/pkgconfig/xmlb.pc usr/bin/xb-tool; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libxmlb: missing $f" >&2; exit 1; }
done
echo "libxmlb: staged $LIBXMLB_VERSION"
