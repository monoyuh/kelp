#!/usr/bin/env bash
# xinit — xinit and startx X session launchers (default terminal underterm). Enabled in ALL_PACKAGES for the 0.6 X11 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xinit-1.4.4.tar.xz" \
    "https://www.x.org/releases/individual/app/xinit-1.4.4.tar.xz"
SRC="$(extract_source "xinit-1.4.4.tar.xz" "xinit-1.4.4")"
cd "$SRC"

stage_deps_prefix "$WORK/xinit-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM libXpm libXft libfontenc harfbuzz imlib2 libXt libXmu

# startx generates Xauth cookies. The CI runner has util-linux mcookie, but
# Kelp does not, so bake in a command built from packages Kelp ships.
ac_cv_path_MCOOKIE="/usr/bin/openssl rand -hex 16" \
./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --without-launchd \
    --with-xterm=/usr/bin/underterm \
    --with-xserver=/usr/bin/X \
    --with-xauth=/usr/bin/xauth \
    --with-xinit=/usr/bin/xinit \
    --with-xinitdir=/etc/X11/xinit
make -j"$JOBS"
make DESTDIR="$STAGE" install

# The session entry (/etc/X11/xinit/xinitrc) comes from kelp-desktop, which
# starts Kelp WM (/usr/bin/kelp-wm); do not ship upstream's twm/xclock/xterm demo file.
rm -f "$STAGE/etc/X11/xinit/xinitrc"

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
if [ -d "$STAGE/usr/lib" ]; then
    find "$STAGE/usr/lib" -maxdepth 1 -type f \( -name '*.so' -o -name '*.so.*' \) \
        -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
fi
[ -f "$STAGE/usr/bin/xinit" ] || { echo "xinit: missing /usr/bin/xinit" >&2; exit 1; }
[ -f "$STAGE/usr/bin/startx" ] || { echo "xinit: missing /usr/bin/startx" >&2; exit 1; }
grep -q '/usr/bin/openssl rand -hex 16' "$STAGE/usr/bin/startx" \
    || { echo "xinit: startx cookie command is not self-contained" >&2; exit 1; }
# xinit is ELF; startx is a shell script and must not be passed to strip.
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/xinit"
echo "xinit: staged $XINIT_VERSION"
