#!/usr/bin/env bash
# cava — console audio spectrum visualizer. The release tarball has no
# generated configure, so autogen.sh runs autoreconf; host autoconf/automake/
# libtool are CI build tools. Before autoreconf, obsolete/problematic macros
# (AC_PROG_CC_STDC, AC_PROG_OBJC needing an ObjC compiler, AM_PROG_LIBTOOL
# triggering automake -Werror warnings) are removed and m4/ is created for
# ACLOCAL_AMFLAGS = -I m4. The generated configure contains bash-only [[ ]]
# tests, so it is run with bash rather than dash. Inputs enabled: ALSA,
# PulseAudio (libpulse-simple) and PipeWire, i.e. the three audio stacks Kelp
# packages. SDL/GLSL, JACK, PortAudio, sndio, OSS, coreaudio and the tty
# console font are disabled. A small ncursesw6-config shim points the curses
# probe at the staged Kelp ncurses instead of any host dev package.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "cava-$CAVA_VERSION.tar.gz" \
    "https://github.com/karlstav/cava/archive/refs/tags/$CAVA_VERSION.tar.gz"
SRC="$(extract_source "cava-$CAVA_VERSION.tar.gz" "cava-$CAVA_VERSION")"
cd "$SRC"

for tool in autoconf automake libtoolize pkg-config make; do
    command -v "$tool" >/dev/null 2>&1 || die "cava: missing build tool $tool"
done

DEPS="$WORK/cava-deps"
stage_deps_prefix "$DEPS" ncurses fftw iniparser alsa-lib pulseaudio pipewire \
    dbus glib expat pcre2 libffi zlib libsndfile
# libpulse.so.0 and libpulse-simple.so.0 need libpulsecommon-17.0.so, which
# lives in PulseAudio's private libdir.
export LDFLAGS="$LDFLAGS -Wl,-rpath-link,$DEPS/usr/lib/pulseaudio"

# Kelp's ncurses ships ncurses.h; provide curses.h as well if absent.
if [ ! -e "$DEPS/usr/include/curses.h" ]; then
    printf '#include <ncurses.h>\n' > "$DEPS/usr/include/curses.h"
fi

# Prefer the staged wide-char curses config over any host tool.
HOSTBIN="$WORK/cava-hostbin"
rm -rf "$HOSTBIN"
mkdir -p "$HOSTBIN"
cat > "$HOSTBIN/ncursesw6-config" <<EOF_CURSES
#!/bin/sh
case "\$1" in
  --cflags) echo "-I$DEPS/usr/include" ;;
  --libs) echo "-L$DEPS/usr/lib -lncursesw" ;;
  *) exit 1 ;;
esac
EOF_CURSES
chmod +x "$HOSTBIN/ncursesw6-config"
export PATH="$HOSTBIN:$PATH"

# Drop obsolete macros (no ObjC needed, no automake -Werror warnings) and
# provide the m4 directory declared by ACLOCAL_AMFLAGS.
sed -i \
    -e '/^[[:space:]]*AC_PROG_CC_STDC[[:space:]]*$/d' \
    -e '/^[[:space:]]*AC_PROG_OBJC[[:space:]]*$/d' \
    -e '/^[[:space:]]*AM_PROG_LIBTOOL[[:space:]]*$/d' \
    configure.ac
mkdir -p m4
sh autogen.sh
# GCC 16 defaults to C23; build the old C sources as C17.
export CFLAGS="$CFLAGS -std=gnu17"

bash ./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-input_portaudio \
    --disable-input_coreaudio \
    --disable-input_coreaudio_tap \
    --disable-input_sndio \
    --disable-input_oss \
    --disable-input_jack \
    --disable-output_sdl \
    --disable-output_sdl_glsl \
    --disable-cava_font \
    --disable-asan \
    --disable-tsan \
    --disable-ubsan

make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/bin/cava"
[ -x "$STAGE/usr/bin/cava" ] || { echo "cava: missing binary" >&2; exit 1; }
echo "cava: staged $CAVA_VERSION"
