#!/usr/bin/env bash
# fuse3 — libfuse3 plus the fusermount3/mount.fuse3 helpers and /etc/fuse.conf.
# Built without examples, tests, io_uring, udev rules, init script or setuid
# root ownership; the man pages installed by the utils subdirectory are
# removed after installation.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "fuse-$FUSE3_VERSION.tar.gz" \
    "https://github.com/libfuse/libfuse/releases/download/fuse-$FUSE3_VERSION/fuse-$FUSE3_VERSION.tar.gz"
SRC="$(extract_source "fuse-$FUSE3_VERSION.tar.gz" "fuse-$FUSE3_VERSION")"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "fuse3: missing build tool $tool"
done
# No link-time package dependencies, but keep pkg-config from probing host
# libraries for the optional udev/uring/numa checks.
DEPS="$WORK/fuse3-deps"
stage_deps_prefix "$DEPS"

CROSS="$WORK/fuse3-cross.ini"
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

BUILDDIR="$WORK/build-fuse3"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --sysconfdir=/etc \
    --buildtype=release \
    --default-library=shared \
    -Ddisable-mtab=true \
    -Dudevrulesdir= \
    -Dinitscriptdir= \
    -Dutils=true \
    -Dexamples=false \
    -Dtests=false \
    -Duseroot=false \
    -Denable-io-uring=false \
    -Denable-custom-io=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libfuse3.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/fusermount3"
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/sbin/mount.fuse3"
for f in usr/lib/libfuse3.so.4 usr/include/fuse3/fuse.h \
         usr/lib/pkgconfig/fuse3.pc usr/bin/fusermount3 \
         usr/sbin/mount.fuse3 etc/fuse.conf; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "fuse3: missing $f" >&2; exit 1; }
done
echo "fuse3: staged $FUSE3_VERSION"
