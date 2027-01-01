#!/usr/bin/env bash
# bubblewrap — unprivileged sandbox helper used by Flatpak. Built with
# libcap and without SELinux, tests, man pages or shell completions.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "bubblewrap-$BUBBLEWRAP_VERSION.tar.xz" \
    "https://github.com/containers/bubblewrap/releases/download/v$BUBBLEWRAP_VERSION/bubblewrap-$BUBBLEWRAP_VERSION.tar.xz"
SRC="$(extract_source "bubblewrap-$BUBBLEWRAP_VERSION.tar.xz" "bubblewrap-$BUBBLEWRAP_VERSION")"

for tool in meson ninja pkg-config python3; do
    command -v "$tool" >/dev/null 2>&1 || die "bubblewrap: missing build tool $tool"
done
DEPS="$WORK/bubblewrap-deps"
stage_deps_prefix "$DEPS" libcap

CROSS="$WORK/bubblewrap-cross.ini"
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

BUILDDIR="$WORK/build-bubblewrap"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dselinux=disabled \
    -Dtests=false \
    -Dman=disabled \
    -Dbash_completion=disabled \
    -Dzsh_completion=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/bwrap"
# Kelp's live ISO runs from the kernel initramfs rootfs, where pivot_root(2)
# cannot move off the namespace root. Keep the real bwrap under libexec and
# install a launcher at /usr/bin/bwrap: on a rootfs root it re-execs bwrap
# from a recursive bind mount of / so the sandbox works, while installed
# systems with a normal disk root take the direct exec path.
mkdir -p "$STAGE/usr/libexec/bubblewrap"
mv "$STAGE/usr/bin/bwrap" "$STAGE/usr/libexec/bubblewrap/bwrap"
install -m 0755 "$ROOT/packages/bubblewrap/bwrap-launcher.sh" "$STAGE/usr/bin/bwrap"
[ -x "$STAGE/usr/bin/bwrap" ] || { echo "bubblewrap: missing usr/bin/bwrap launcher" >&2; exit 1; }
[ -x "$STAGE/usr/libexec/bubblewrap/bwrap" ] || { echo "bubblewrap: missing usr/libexec/bubblewrap/bwrap" >&2; exit 1; }
echo "bubblewrap: staged $BUBBLEWRAP_VERSION"
