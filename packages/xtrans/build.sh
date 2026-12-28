#!/usr/bin/env bash
# xtrans — X transport headers needed by libX11/Xorg. Header-only package.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xtrans-$XTRANS_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/lib/xtrans-$XTRANS_VERSION.tar.xz"
SRC="$(extract_source "xtrans-$XTRANS_VERSION.tar.xz" "xtrans-$XTRANS_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc"
[ -f "$STAGE/usr/include/X11/Xtrans/Xtrans.h" ] \
    || { echo "xtrans: missing Xtrans.h" >&2; exit 1; }
echo "xtrans: staged $XTRANS_VERSION"
