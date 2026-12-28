#!/usr/bin/env bash
# nano — small, familiar console text editor. This is Peregrine's editor
# instead of vim. Optional features that pull in extra dependencies (NLS,
# libmagic, spell checker, linter) are disabled; syntax highlighting uses the
# bundled /usr/share/nano definitions.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "nano-$NANO_VERSION.tar.xz" \
    "https://www.nano-editor.org/dist/v${NANO_VERSION%%.*}/nano-$NANO_VERSION.tar.xz"
SRC="$(extract_source "nano-$NANO_VERSION.tar.xz" "nano-$NANO_VERSION")"

NC="$WORK/stage/ncurses"
[ -f "$NC/usr/include/ncurses.h" ] && [ -e "$NC/usr/lib/libncursesw.so" ] \
    || die "nano: ncurses stage missing (build ncurses first)"

cd "$SRC"
# nano 9.4's bundled gnulib open.c calls close() without including
# <unistd.h>; GCC 16 rejects implicit function declarations by default.
sed -i '/^#include <sys\/stat.h>$/a #include <unistd.h>' lib/open.c

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --sysconfdir=/etc \
    --disable-nls \
    --disable-libmagic \
    --disable-speller \
    --disable-linter \
    --enable-utf8 \
    NCURSESW_CFLAGS="-I$NC/usr/include" \
    NCURSESW_LIBS="-L$NC/usr/lib -Wl,-rpath-link,$NC/usr/lib -lncursesw"
make -j"$JOBS"
make DESTDIR="$STAGE" install

install -D -m 0644 "$ROOT/packages/nano/nanorc" "$STAGE/etc/nanorc"
rm -rf "$STAGE/usr/share/man" "$STAGE/usr/share/info" "$STAGE/usr/share/doc"
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/nano"

for f in usr/bin/nano etc/nanorc usr/share/nano/sh.nanorc; do
    [ -e "$STAGE/$f" ] || { echo "nano: missing $f" >&2; exit 1; }
done
if command -v readelf >/dev/null 2>&1; then
    needed="$(readelf -d "$STAGE/usr/bin/nano" | grep NEEDED || true)"
    case "$needed" in *libncursesw.so*) ;; *) echo "nano: binary does not link libncursesw" >&2; exit 1;; esac
fi
echo "nano: staged $NANO_VERSION"
