#!/usr/bin/env bash
# icewm — lightweight X11 window manager for the planned 0.6 desktop.
# Built with the imlib2 image backend (XPM enabled), XFT/Xinerama/Xrandr,
# no session management (no display manager), no i18n/fribidi/gtk/rsvg and
# no sound. Staged recipe; not yet in ALL_PACKAGES until the full X11 stack
# is enabled.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "icewm-$ICEWM_VERSION.tar.lz" \
    "https://github.com/ice-wm/icewm/releases/download/$ICEWM_VERSION/icewm-$ICEWM_VERSION.tar.lz"
command -v lzip >/dev/null 2>&1 || die "icewm: lzip is required to unpack the release tarball"
if [ ! -d "$WORK/src/icewm-$ICEWM_VERSION" ]; then
    mkdir -p "$WORK/src"
    lzip -dc "$SOURCES/icewm-$ICEWM_VERSION.tar.lz" | tar -xf - -C "$WORK/src"
fi
SRC="$WORK/src/icewm-$ICEWM_VERSION"
cd "$SRC"

DEPS_PKGS=(zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng
    freetype fontconfig libX11 libXext libXrender libXfixes libXcursor
    libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM libXpm
    libXft libfontenc harfbuzz imlib2 libXt libXmu libxkbfile)
DEPS="$WORK/icewm-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

CC="$TARGET-gcc" CXX="$TARGET-g++" \
./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --sysconfdir=/etc \
    --disable-nls \
    --disable-i18n \
    --disable-sm \
    --disable-xres \
    --disable-fribidi \
    --disable-menus-fdo \
    --disable-librsvg \
    --disable-gdk-pixbuf \
    --enable-imlib2 \
    --enable-xpm \
    --with-icesound=no \
    --with-xterm=underterm
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/locale"
find "$STAGE/usr/bin" -maxdepth 1 -type f -name 'icewm*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
[ -x "$STAGE/usr/bin/icewm" ] || { echo "icewm: missing icewm binary" >&2; exit 1; }
[ -x "$STAGE/usr/bin/icewm-session" ] || { echo "icewm: missing icewm-session binary" >&2; exit 1; }
[ -d "$STAGE/usr/share/icewm" ] || { echo "icewm: missing /usr/share/icewm data" >&2; exit 1; }
echo "icewm: staged $ICEWM_VERSION"
