#!/usr/bin/env bash
# at-spi2-core — built in ATK-only mode. Kelp's default desktop has no
# D-Bus daemon requirement, so only libatk-1.0 (the accessibility toolkit
# GTK3 links against) is built; the at-spi registry, bus launcher, atk-adaptor
# and XML/D-Bus pieces are skipped. A small source patch also drops the
# otherwise-unconditional libxml2 dependency in atk-only mode.
# Staged for the Firefox chain, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "at-spi2-core-$AT_SPI2_CORE_VERSION.tar.xz" \
    "https://download.gnome.org/sources/at-spi2-core/${AT_SPI2_CORE_VERSION%.*}/at-spi2-core-$AT_SPI2_CORE_VERSION.tar.xz"
SRC="$(extract_source "at-spi2-core-$AT_SPI2_CORE_VERSION.tar.xz" "at-spi2-core-$AT_SPI2_CORE_VERSION")"

python3 - "$SRC/meson.build" <<'PY_PATCH'
import sys

path = sys.argv[1]
text = open(path).read()
old = "libxml_dep = dependency('libxml-2.0', version: libxml_req_version)\n"
new = (
    "if not get_option('atk_only')\n"
    "  libxml_dep = dependency('libxml-2.0', version: libxml_req_version)\n"
    "endif\n"
)
assert old in text
text = text.replace(old, new, 1)
old = "if xgettext.found()\n  subdir('po')\nendif\n"
new = "if xgettext.found() and not get_option('atk_only')\n  subdir('po')\nendif\n"
assert old in text
text = text.replace(old, new, 1)
open(path, 'w').write(text)
PY_PATCH

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "at-spi2-core: missing build tool $tool"
done
DEPS="$WORK/at-spi2-core-deps"
stage_deps_prefix "$DEPS" zlib pcre2 libffi glib

CROSS="$WORK/at-spi2-core-cross.ini"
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

BUILDDIR="$WORK/build-at-spi2-core"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Datk_only=true \
    -Dintrospection=disabled \
    -Ddocs=false \
    -Dx11=disabled \
    -Duse_systemd=false \
    -Dgtk2_atk_adaptor=false \
    -Ddbus_glib=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc" \
    "$STAGE/usr/share/locale"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libatk-1.0.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libatk-1.0.so.0 usr/include/atk-1.0/atk/atk.h \
         usr/lib/pkgconfig/atk.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "at-spi2-core: missing $f" >&2; exit 1; }
done
echo "at-spi2-core: staged $AT_SPI2_CORE_VERSION (ATK only)"
