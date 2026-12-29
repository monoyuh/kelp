#!/usr/bin/env bash
# nspr — Netscape Portable Runtime, a hard dependency of NSS. Out-of-tree
# cross autotools build: HOST_CC builds nsinstall/nspr-config host tools,
# the target compiler builds the libraries. Staged for the Firefox chain,
# not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "nspr-$NSPR_VERSION.tar.gz" \
    "https://archive.mozilla.org/pub/nspr/releases/v$NSPR_VERSION/src/nspr-$NSPR_VERSION.tar.gz"
SRC="$(extract_source "nspr-$NSPR_VERSION.tar.gz" "nspr-$NSPR_VERSION")/nspr"

BUILDDIR="$WORK/build-nspr"
rm -rf "$BUILDDIR"
mkdir -p "$BUILDDIR"
cd "$BUILDDIR"
HOST_CC=gcc CC="$TARGET-gcc" CXX="$TARGET-g++" \
    "$SRC/configure" \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --enable-64bit \
    --enable-ipv6 \
    --with-pthreads \
    --disable-debug \
    --enable-optimize
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/aclocal"
for lib in nspr4 plc4 plds4; do
    f="$STAGE/usr/lib/lib$lib.so"
    if [ -e "$f" ] || [ -L "$f" ]; then
        real="$(readlink -f "$f")"
        [ -f "$real" ] && "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$real"
    fi
    rm -f "$STAGE/usr/lib/lib$lib.a"
done
for f in usr/lib/libnspr4.so usr/include/nspr/pr.h \
         usr/lib/pkgconfig/nspr.pc usr/bin/nspr-config; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "nspr: missing $f" >&2; exit 1; }
done
echo "nspr: staged $NSPR_VERSION"
