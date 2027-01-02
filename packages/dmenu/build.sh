#!/usr/bin/env bash
# dmenu — suckless dynamic menu for X11, plus dmenu_path/dmenu_run and the
# stest helper. Opt-in package: not installed in the live ISO or default
# Kelp WM session. The Makefile is pointed at the staged X11/Xft/Fontconfig
# prefix because its default config references host /usr/X11R6 paths.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "dmenu-$DMENU_VERSION.tar.gz" \
    "https://dl.suckless.org/tools/dmenu-$DMENU_VERSION.tar.gz"
SRC="$(extract_source "dmenu-$DMENU_VERSION.tar.gz" "dmenu-$DMENU_VERSION")"
cd "$SRC"

DEPS="$WORK/dmenu-deps"
stage_deps_prefix "$DEPS" zlib libpng expat freetype fontconfig \
    xorgproto xtrans libXau libXdmcp xcb-proto libxcb \
    libX11 libXext libXrender libXinerama libXft

make -j"$JOBS" \
    CC="$TARGET-gcc" \
    VERSION="$DMENU_VERSION" \
    PREFIX=/usr \
    MANPREFIX=/usr/share/man \
    X11INC="$DEPS/usr/include" \
    X11LIB="$DEPS/usr/lib" \
    FREETYPEINC="$DEPS/usr/include/freetype2" \
    LIBS="-L$DEPS/usr/lib -lX11 -lXinerama -lfontconfig -lXft -Wl,-rpath-link,$DEPS/usr/lib" \
    DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc"
for f in usr/bin/dmenu usr/bin/stest; do
    [ -x "$STAGE/$f" ] || { echo "dmenu: missing executable $f" >&2; exit 1; }
    "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/$f"
done
for f in usr/bin/dmenu_run usr/bin/dmenu_path usr/share/man/man1/dmenu.1 \
         usr/share/man/man1/stest.1; do
    [ -e "$STAGE/$f" ] || { echo "dmenu: missing $f" >&2; exit 1; }
done
for f in usr/bin/dmenu_run usr/bin/dmenu_path; do
    [ -x "$STAGE/$f" ] || { echo "dmenu: not executable: $f" >&2; exit 1; }
    [ "$(head -n 1 "$STAGE/$f")" = '#!/bin/sh' ] \
        || { echo "dmenu: $f is not a /bin/sh script" >&2; exit 1; }
done
grep -q '/bin/sh' "$STAGE/usr/bin/dmenu_run" \
    || { echo "dmenu: dmenu_run does not default to /bin/sh" >&2; exit 1; }
echo "dmenu: staged $DMENU_VERSION"
