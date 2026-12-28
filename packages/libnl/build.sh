#!/usr/bin/env bash
# libnl — netlink libraries required by wpa_supplicant's nl80211 driver
# (and useful for future iw/iproute2 packages).
set -euo pipefail
source "$ROOT/scripts/lib.sh"

tag="libnl3_${LIBNL_VERSION#3.}"
tag="${tag//./_}"
fetch_source "libnl-$LIBNL_VERSION.tar.gz" \
    "https://github.com/thom311/libnl/releases/download/$tag/libnl-$LIBNL_VERSION.tar.gz"
SRC="$(extract_source "libnl-$LIBNL_VERSION.tar.gz" "libnl-$LIBNL_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --prefix=/usr \
    --sysconfdir=/etc \
    --libdir=/usr/lib \
    --disable-static \
    --disable-debug \
    --disable-cli
make -j"$JOBS"
make DESTDIR="$STAGE" install

# Libtool archives, libnl's optional CLI man pages and command-line tools are
# not part of this package (the CLI was disabled above).
rm -f "$STAGE"/usr/lib/*.la
rm -rf "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name '*.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libnl-3.so.200 usr/lib/libnl-genl-3.so.200 \
         usr/lib/libnl-route-3.so.200 usr/lib/pkgconfig/libnl-3.0.pc \
         etc/libnl/classid etc/libnl/pktloc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] || { echo "libnl: missing $f" >&2; exit 1; }
done
echo "libnl: staged $LIBNL_VERSION"
