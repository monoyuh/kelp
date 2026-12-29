#!/usr/bin/env bash
# libffi — foreign function interface closures. GLib/GObject uses it even
# with introspection disabled. Staged for the Firefox dependency chain,
# not in ALL_PACKAGES yet.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libffi-$LIBFFI_VERSION.tar.gz" \
    "https://github.com/libffi/libffi/releases/download/v$LIBFFI_VERSION/libffi-$LIBFFI_VERSION.tar.gz"
SRC="$(extract_source "libffi-$LIBFFI_VERSION.tar.gz" "libffi-$LIBFFI_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-docs
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/info"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libffi.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libffi.so.8 usr/lib/libffi.a usr/include/ffi.h usr/lib/pkgconfig/libffi.pc; do
    if [ "$f" = usr/lib/libffi.a ]; then
        [ ! -e "$STAGE/$f" ] || { echo "libffi: static archive was installed" >&2; exit 1; }
        continue
    fi
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libffi: missing $f" >&2; exit 1; }
done
echo "libffi: staged $LIBFFI_VERSION"
