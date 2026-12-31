#!/usr/bin/env bash
# zstd — libzstd plus the zstd/zstd-frugal CLI and helper scripts. zlib,
# lzma and lz4 support are disabled to keep the dependency graph small; man
# pages are removed after install.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "zstd-$ZSTD_VERSION.tar.gz" \
    "https://github.com/facebook/zstd/releases/download/v$ZSTD_VERSION/zstd-$ZSTD_VERSION.tar.gz"
SRC="$(extract_source "zstd-$ZSTD_VERSION.tar.gz" "zstd-$ZSTD_VERSION")"

for tool in meson ninja pkg-config python3; do
    command -v "$tool" >/dev/null 2>&1 || die "zstd: missing build tool $tool"
done

CROSS="$WORK/zstd-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
cpp = '$TARGET-g++'
ar = '$TARGET-ar'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
pkg-config = 'pkg-config'

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-zstd"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC/build/meson" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dzlib=disabled \
    -Dlzma=disabled \
    -Dlz4=disabled \
    -Dbin_programs=true \
    -Dbin_contrib=false \
    -Dbin_tests=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/man" "$STAGE/usr/share/doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libzstd.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for bin in zstd zstd-frugal; do
    [ -x "$STAGE/usr/bin/$bin" ] || { echo "zstd: missing $bin" >&2; exit 1; }
    "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/$bin"
done
chmod 0755 "$STAGE/usr/bin/zstdgrep" "$STAGE/usr/bin/zstdless"
for f in usr/lib/libzstd.so.1 usr/include/zstd.h usr/include/zdict.h \
         usr/include/zstd_errors.h usr/lib/pkgconfig/libzstd.pc \
         usr/bin/zstd usr/bin/zstdgrep usr/bin/zstdless; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "zstd: missing $f" >&2; exit 1; }
done
echo "zstd: staged $ZSTD_VERSION"
