#!/usr/bin/env bash
# ncurses — wide-character curses library (libncursesw) and the terminfo
# database. Needed by nano; trimmed to the runtime library, headers and the
# common terminal descriptions so the package stays small.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "ncurses-$NCURSES_VERSION.tar.gz" \
    "https://ftp.gnu.org/gnu/ncurses/ncurses-$NCURSES_VERSION.tar.gz"
SRC="$(extract_source "ncurses-$NCURSES_VERSION.tar.gz" "ncurses-$NCURSES_VERSION")"
cd "$SRC"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --with-shared \
    --without-normal \
    --without-debug \
    --without-profile \
    --without-cxx \
    --without-cxx-binding \
    --without-ada \
    --without-manpages \
    --without-tests \
    --enable-widec \
    --enable-pc-files \
    --with-pkg-config-libdir=/usr/lib/pkgconfig \
    --with-terminfo-dirs=/etc/terminfo:/lib/terminfo:/usr/share/terminfo \
    --with-default-terminfo-dir=/usr/share/terminfo \
    --with-build-cc="${BUILD_CC:-gcc}" \
    --disable-nls
make -j"$JOBS"
make DESTDIR="$STAGE" install

# Drop optional libraries, tools and docs. nano only needs libncursesw, its
# headers and terminfo; BusyBox already provides clear, and tic/tput etc. are
# not required at runtime.
rm -rf "$STAGE/usr/bin" "$STAGE/usr/share/tabset" \
       "$STAGE/usr/share/man" "$STAGE/usr/share/info"
rm -f "$STAGE"/usr/lib/lib{form,menu,panel}w.so* \
      "$STAGE"/usr/lib/libncursesw.a "$STAGE"/usr/lib/*.la \
      "$STAGE"/usr/lib/pkgconfig/{formw,menuw,panelw}.pc

# Keep the terminal descriptions a normal console, serial line, ssh and
# terminal emulator actually use instead of the full ~2900-entry database.
keep="linux linux-16color vt100 vt102 vt220 vt52 ansi dumb \
xterm xterm-color xterm-256color xterm-direct xterm-kitty \
screen screen-256color screen-bce screen-256color-bce \
tmux tmux-256color rxvt rxvt-256color rxvt-unicode rxvt-unicode-256color \
st st-256color alacritty alacritty-direct kitty foot foot-direct \
putty putty-256color cons25"
find "$STAGE/usr/share/terminfo" ! -type d | while read -r f; do
    name=${f##*/}
    case " $keep " in
        *" $name "*) ;;
        *) rm -f "$f" ;;
    esac
done
find "$STAGE/usr/share/terminfo" -type d -empty -delete
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libncursesw.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +

for f in usr/lib/libncursesw.so.6 usr/include/ncurses.h \
         usr/share/terminfo/l/linux usr/share/terminfo/x/xterm-256color; do
    [ -e "$STAGE/$f" ] || { echo "ncurses: missing $f" >&2; exit 1; }
done
echo "ncurses: staged $NCURSES_VERSION"
