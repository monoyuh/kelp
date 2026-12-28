#!/usr/bin/env bash
# xorgproto — X11 protocol headers and pkg-config files. Header-only build
# dependency for Xlib/xcb/Xorg; staged for the 0.6 X11 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xorgproto-$XORGPROTO_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/proto/xorgproto-$XORGPROTO_VERSION.tar.xz"
SRC="$(extract_source "xorgproto-$XORGPROTO_VERSION.tar.xz" "xorgproto-$XORGPROTO_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --enable-legacy
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc"
[ -f "$STAGE/usr/include/X11/X.h" ] || { echo "xorgproto: missing X.h" >&2; exit 1; }
# libX11 needs the legacy XKBgeom.h; libXfont2 and xf86-video-fbdev need fontsproto.pc.
[ -f "$STAGE/usr/include/X11/extensions/XKBgeom.h" ] \
    || { echo "xorgproto: missing XKBgeom.h" >&2; exit 1; }
for pc in xproto.pc fontsproto.pc; do
    [ -n "$(find "$STAGE" -name "$pc" -print -quit)" ] \
        || { echo "xorgproto: missing $pc" >&2; exit 1; }
done
echo "xorgproto: staged $XORGPROTO_VERSION"
