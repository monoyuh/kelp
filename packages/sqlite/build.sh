#!/usr/bin/env bash
# sqlite — thread-safe SQLite library + CLI, built from the upstream
# autoconf tarball. FTS3/4/5, RTREE, JSON, math and session extensions are on
# to match the SQLite feature set Firefox expects; readline is disabled
# because the base image has no readline. Staged for the Firefox chain, not
# yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

SQLITE_ARCHIVE="sqlite-autoconf-${SQLITE_VERSION//./}.tar.gz"
fetch_source "$SQLITE_ARCHIVE" "https://www.sqlite.org/2026/$SQLITE_ARCHIVE"
SQLITE_DIR="sqlite-autoconf-${SQLITE_VERSION//./}"
SRC="$(extract_source "$SQLITE_ARCHIVE" "$SQLITE_DIR")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-readline \
    --enable-fts3 \
    --all
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libsqlite3.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
[ -f "$STAGE/usr/bin/sqlite3" ] \
    && "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/sqlite3"
for f in usr/lib/libsqlite3.so.0 usr/include/sqlite3.h usr/lib/pkgconfig/sqlite3.pc usr/bin/sqlite3; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "sqlite: missing $f" >&2; exit 1; }
done
echo "sqlite: staged $SQLITE_VERSION"
