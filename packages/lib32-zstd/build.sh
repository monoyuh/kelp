#!/usr/bin/env bash
# lib32-zstd — 32-bit libzstd (library only), required by Mesa's 32-bit
# RADV/radeonsi on-disk shader cache. The zstd CLI is not duplicated.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

fetch_source "zstd-$ZSTD_VERSION.tar.gz" \
    "https://github.com/facebook/zstd/releases/download/v$ZSTD_VERSION/zstd-$ZSTD_VERSION.tar.gz"
SRC="$(extract_source "zstd-$ZSTD_VERSION.tar.gz" "zstd-$ZSTD_VERSION")"

for tool in meson ninja pkg-config python3; do
    command -v "$tool" >/dev/null 2>&1 || die "lib32-zstd: missing build tool $tool"
done

CROSS="$WORK/lib32-zstd-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET32-gcc'
ar = '$TARGET32-ar'
ranlib = '$TARGET32-ranlib'
strip = '$TOOLCHAIN32/bin/$TARGET32-strip'
pkg-config = 'pkg-config'

[host_machine]
system = 'linux'
cpu_family = 'x86'
cpu = 'i686'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-lib32-zstd"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC/build/meson" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib32 \
    --buildtype=release \
    --default-library=shared \
    -Dzlib=disabled \
    -Dlzma=disabled \
    -Dlz4=disabled \
    -Dbin_programs=false \
    -Dbin_contrib=false \
    -Dbin_tests=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/man" "$STAGE/usr/share/doc"
rm -f "$STAGE$LIBDIR32"/*.la
find "$STAGE$LIBDIR32" -maxdepth 1 -type f -name 'libzstd.so.*' \
    -exec "$TOOLCHAIN32/bin/$TARGET32-strip" --strip-unneeded {} +
for f in usr/lib32/libzstd.so.1 usr/include/zstd.h \
         usr/lib32/pkgconfig/libzstd.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-zstd: missing $f" >&2; exit 1; }
done
if [ -e "$STAGE/usr/bin/zstd" ]; then
    echo "lib32-zstd: unexpected zstd binary in library-only package" >&2
    exit 1
fi
echo "lib32-zstd: staged $ZSTD_VERSION"
