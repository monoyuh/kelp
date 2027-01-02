#!/usr/bin/env bash
# libsigcpp — libsigc++ 2.12 C++ signal/slot library. Release tarballs ship
# the generated sources, so maintainer mode (perl/m4/gmmproc) stays disabled
# and docs/examples/tests are not built.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libsigcpp-$LIBSIGCPP_VERSION.tar.xz" \
    "https://download.gnome.org/sources/libsigc++/2.12/libsigc++-$LIBSIGCPP_VERSION.tar.xz"
SRC="$(extract_source "libsigcpp-$LIBSIGCPP_VERSION.tar.xz" "libsigc++-$LIBSIGCPP_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "libsigcpp: missing build tool $tool"
done

DEPS="$WORK/libsigcpp-deps"
stage_deps_prefix "$DEPS" gcc-runtime

CROSS="$WORK/libsigcpp-cross.ini"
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

BUILDDIR="$WORK/build-libsigcpp"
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
    -Dbuild-tests=false \
    -Dbenchmark=false \
    -Dvalidation=false \
    -Dbuild-pdf=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libsigc-2.0.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libsigc-2.0.so.0 usr/lib/pkgconfig/sigc++-2.0.pc \
         usr/include/sigc++-2.0/sigc++/sigc++.h; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libsigcpp: missing $f" >&2; exit 1; }
done
echo "libsigcpp: staged $LIBSIGCPP_VERSION"
