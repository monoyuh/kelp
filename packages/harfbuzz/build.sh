#!/usr/bin/env bash
# harfbuzz — text shaping library used by underterm with FreeType faces.
# Upstream is meson-only; optional GLib/ICU/Cairo/graphite/introspection are
# disabled so only the core library (with hb-ft) is built. Staged for the
# 0.6 X11 stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "harfbuzz-$HARFBUZZ_VERSION.tar.xz" \
    "https://github.com/harfbuzz/harfbuzz/releases/download/$HARFBUZZ_VERSION/harfbuzz-$HARFBUZZ_VERSION.tar.xz"
SRC="$(extract_source "harfbuzz-$HARFBUZZ_VERSION.tar.xz" "harfbuzz-$HARFBUZZ_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "harfbuzz: missing build tool $tool"
done
for dep in zlib libpng freetype fontconfig; do
    [ -d "$WORK/stage/$dep/usr" ] \
        || die "harfbuzz: $WORK/stage/$dep missing (build $dep first)"
done
DEPS="$WORK/harfbuzz-deps"
stage_deps_prefix "$DEPS" zlib libpng freetype fontconfig

CROSS="$WORK/harfbuzz-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
cpp = '$TARGET-g++'
ar = '$TARGET-ar'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-I$DEPS/usr/include']
cpp_args = ['-I$DEPS/usr/include']
c_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']
cpp_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']

[properties]
sys_root = '$DEPS'

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-harfbuzz"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dfreetype=enabled \
    -Dglib=disabled \
    -Dgobject=disabled \
    -Dcairo=disabled \
    -Dchafa=disabled \
    -Dpng=disabled \
    -Dzlib=disabled \
    -Dicu=disabled \
    -Dgraphite=disabled \
    -Dgraphite2=disabled \
    -Dfontations=disabled \
    -Dtests=disabled \
    -Dintrospection=disabled \
    -Ddocs=disabled \
    -Dutilities=disabled \
    -Dgpu_demo=disabled \
    -Dsubset=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libharfbuzz*.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libharfbuzz.so.0 usr/include/harfbuzz/hb.h usr/lib/pkgconfig/harfbuzz.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "harfbuzz: missing $f" >&2; exit 1; }
done
# hb-ft must be present: underterm calls hb_ft_font_create_referenced().
nm -D "$STAGE/usr/lib/libharfbuzz.so.0" 2>/dev/null | grep -q ' hb_ft_font_create_referenced$' \
    || { echo "harfbuzz: libharfbuzz was built without hb-ft" >&2; exit 1; }
echo "harfbuzz: staged $HARFBUZZ_VERSION"
