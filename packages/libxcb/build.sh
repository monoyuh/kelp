#!/usr/bin/env bash
# libxcb — core X protocol C binding plus the standard extension libraries
# (shm, xkb, render, randr, shape, xfixes, ...). Needed by libX11, underterm
# and Xorg on the 0.6 X11 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libxcb-$LIBXCB_VERSION.tar.xz" \
    "https://xcb.freedesktop.org/dist/libxcb-$LIBXCB_VERSION.tar.xz"
SRC="$(extract_source "libxcb-$LIBXCB_VERSION.tar.xz" "libxcb-$LIBXCB_VERSION")"
cd "$SRC"

# xau.pc and xdmcp.pc carry `Requires: xproto`, so xorgproto must be
# present for pkg-config to resolve them.
DEPS_PKGS=(xorgproto libXau libXdmcp xcb-proto)
for dep in "${DEPS_PKGS[@]}"; do
    [ -d "$WORK/stage/$dep/usr" ] \
        || die "libxcb: $WORK/stage/$dep missing (build $dep first)"
done
DEPS="$WORK/libxcb-deps"
rm -rf "$DEPS"
mkdir -p "$DEPS"
for dep in "${DEPS_PKGS[@]}"; do cp -a "$WORK/stage/$dep/." "$DEPS/"; done

export PKG_CONFIG_LIBDIR="$DEPS/usr/lib/pkgconfig:$DEPS/usr/share/pkgconfig"
export PKG_CONFIG_PATH=""
export PKG_CONFIG_SYSROOT_DIR="$DEPS"
export CPPFLAGS="${CPPFLAGS:-} -I$DEPS/usr/include"
export LDFLAGS="${LDFLAGS:-} -L$DEPS/usr/lib -Wl,-rpath-link,$DEPS/usr/lib"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-devel-docs
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libxcb*.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libxcb.so.1 usr/lib/libxcb-shm.so.0 usr/lib/libxcb-xkb.so.1 \
         usr/include/xcb/xcb.h usr/lib/pkgconfig/xcb.pc \
         usr/lib/pkgconfig/xcb-shm.pc usr/lib/pkgconfig/xcb-xkb.pc \
         usr/lib/pkgconfig/xcb-glx.pc usr/lib/pkgconfig/xcb-dri3.pc \
         usr/lib/pkgconfig/xcb-present.pc usr/lib/pkgconfig/xcb-sync.pc \
         usr/lib/pkgconfig/xcb-xfixes.pc usr/lib/pkgconfig/xcb-randr.pc \
         usr/lib/pkgconfig/xcb-render.pc usr/lib/pkgconfig/xcb-xinerama.pc \
         usr/include/xcb/render.h usr/include/xcb/xinerama.h; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libxcb: missing $f" >&2; exit 1; }
done
echo "libxcb: staged $LIBXCB_VERSION"
