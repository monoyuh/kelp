#!/usr/bin/env bash
# kelp-wm — stripped, pure-X11 fork of IceWM 4.2.0.
#
# Built in-tree with the hand-written Makefile instead of IceWM's CMake
# system. Only Xlib, Xext (SHAPE) and Xpm (cached XPM icons) are linked:
# no XRender/XComposite/XDamage/XFixes/Xcursor/Xrandr/Xinerama, no
# Xft/fontconfig/freetype, no Imlib2/gdk-pixbuf, no session manager, no
# NLS or sound. The X server draws core fonts and performs all window
# configure/map operations; the WM never runs a compositor.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

SRC="$ROOT/packages/kelp-wm"
[ -f "$SRC/Makefile" ] || die "kelp-wm: missing in-tree source"
[ -n "${STAGE:-}" ] || die "kelp-wm: STAGE is not set"

DEPS_PKGS=(xorgproto xtrans libXau libXdmcp xcb-proto libxcb libX11 libXext libXpm)
DEPS="$WORK/kelp-wm-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

# Copy the sources into $WORK so the repository tree stays clean.
BUILDDIR="$WORK/build-kelp-wm"
rm -rf "$BUILDDIR"
mkdir -p "$BUILDDIR/src" "$BUILDDIR/obj"
cp "$SRC/Makefile" "$BUILDDIR/Makefile"
cp "$SRC"/src/*.cc "$SRC"/src/*.c "$SRC"/src/*.h "$BUILDDIR/src/"

# Pass the toolchain flags through the environment (not as make command-line
# overrides) so the Makefile's own -std/-include config.h additions apply.
CXX="$TOOLCHAIN/bin/$TARGET-g++" \
CXXFLAGS="$CXXFLAGS -I$DEPS/usr/include" \
LDFLAGS="$LDFLAGS -L$DEPS/usr/lib -Wl,-rpath-link,$DEPS/usr/lib" \
LDLIBS="-lX11 -lXext -lXpm" \
make -C "$BUILDDIR" -j "$JOBS" BUILDDIR="$BUILDDIR/obj"

install -D -m 0755 "$BUILDDIR/kelp-wm" "$STAGE/usr/bin/kelp-wm"
if [ -x "$TOOLCHAIN/bin/$TARGET-strip" ]; then
    "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/bin/kelp-wm"
fi

# Runtime data: XPM icons/taskbar artwork, fallback theme and default config
# templates. KelpAurora and the live keys/menu/startup come from kelp-desktop.
cp -a "$SRC/files/." "$STAGE/"

[ -x "$STAGE/usr/bin/kelp-wm" ] || { echo "kelp-wm: missing kelp-wm binary" >&2; exit 1; }
[ -s "$STAGE/usr/share/icewm/themes/default/default.theme" ] \
    || { echo "kelp-wm: missing /usr/share/icewm data" >&2; exit 1; }
echo "kelp-wm: staged kelp-wm $PKG_VERSION ($(du -sh "$STAGE" | cut -f1))"
