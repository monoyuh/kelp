#!/usr/bin/env bash
# json-glib — JSON parser/generator library used by libostree and Flatpak.
# Introspection, documentation, man pages, translations, tests and
# conformance tests are disabled; only the shared library, headers, .pc and
# the json-glib-validate/json-glib-format utilities are installed.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "json-glib-$JSON_GLIB_VERSION.tar.xz" \
    "https://download.gnome.org/sources/json-glib/${JSON_GLIB_VERSION%.*}/json-glib-$JSON_GLIB_VERSION.tar.xz"
SRC="$(extract_source "json-glib-$JSON_GLIB_VERSION.tar.xz" "json-glib-$JSON_GLIB_VERSION")"

for tool in meson ninja pkg-config python3; do
    command -v "$tool" >/dev/null 2>&1 || die "json-glib: missing build tool $tool"
done
DEPS="$WORK/json-glib-deps"
stage_deps_prefix "$DEPS" zlib pcre2 libffi glib

CROSS="$WORK/json-glib-cross.ini"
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

BUILDDIR="$WORK/build-json-glib"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dintrospection=disabled \
    -Ddocumentation=disabled \
    -Dman=false \
    -Dtests=false \
    -Dconformance=false \
    -Dinstalled_tests=false \
    -Dnls=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libjson-glib-1.0.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for tool in json-glib-validate json-glib-format; do
    if [ -f "$STAGE/usr/bin/$tool" ]; then
        "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/$tool"
    fi
done
for f in usr/lib/libjson-glib-1.0.so.0 \
         usr/include/json-glib-1.0/json-glib/json-glib.h \
         usr/lib/pkgconfig/json-glib-1.0.pc \
         usr/bin/json-glib-validate usr/bin/json-glib-format; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "json-glib: missing $f" >&2; exit 1; }
done
echo "json-glib: staged $JSON_GLIB_VERSION"
