#!/usr/bin/env bash
# xinit — xinit and startx X session launchers (default terminal underterm). Staged for the 0.6 X11 stack; not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xinit-1.4.4.tar.xz" \
    "https://www.x.org/releases/individual/app/xinit-1.4.4.tar.xz"
SRC="$(extract_source "xinit-1.4.4.tar.xz" "xinit-1.4.4")"
cd "$SRC"

stage_deps_prefix "$WORK/xinit-deps" zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng freetype fontconfig libX11 libXext libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM libXpm libXft libfontenc harfbuzz imlib2 libXt libXmu

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-specs \
    --without-launchd \
    --with-xterm=/usr/bin/underterm \
    --with-xserver=/usr/bin/X \
    --with-xauth=/usr/bin/xauth \
    --with-xinit=/usr/bin/xinit \
    --with-xinitdir=/etc/X11/xinit
make -j"$JOBS"
make DESTDIR="$STAGE" install

# The session entry (/etc/X11/xinit/xinitrc) comes from kelp-desktop, which
# starts icewm-session; do not ship upstream's twm/xclock/xterm demo file.
rm -f "$STAGE/etc/X11/xinit/xinitrc"

rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f \( -name '*.so' -o -name '*.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/bin/xinit usr/bin/startx; do
    [ -e "$STAGE/$f" ] || { echo "xinit: missing $f" >&2; exit 1; }
    [ -L "$STAGE/$f" ] || "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/$f"
done
echo "xinit: staged $XINIT_VERSION"
