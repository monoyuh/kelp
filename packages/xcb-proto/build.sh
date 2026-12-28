#!/usr/bin/env bash
# xcb-proto — XML protocol descriptions consumed by libxcb at build time,
# plus the xcbgen Python module. Build dependency of the 0.6 X11 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xcb-proto-$XCB_PROTO_VERSION.tar.xz" \
    "https://xcb.freedesktop.org/dist/xcb-proto-$XCB_PROTO_VERSION.tar.xz"
SRC="$(extract_source "xcb-proto-$XCB_PROTO_VERSION.tar.xz" "xcb-proto-$XCB_PROTO_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
for f in usr/share/xcb/xproto.xml usr/share/pkgconfig/xcb-proto.pc; do
    [ -e "$STAGE/$f" ] || { echo "xcb-proto: missing $f" >&2; exit 1; }
done
echo "xcb-proto: staged $XCB_PROTO_VERSION"
