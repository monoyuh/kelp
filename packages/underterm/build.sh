#!/usr/bin/env bash
# underterm — low-RAM, CPU-drawn terminal, X11 build only (underterm-x11).
# Needs the 0.6 X11 stack (libX11/Xext/Xft/Xrender/xcb, imlib2, fontconfig,
# freetype, harfbuzz, zlib); not in ALL_PACKAGES until those recipes exist.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "underterm-$UNDERTERM_VERSION.tar.gz" \
    "https://github.com/tarilka0gg/underterm/archive/refs/tags/v$UNDERTERM_VERSION.tar.gz"
SRC="$(extract_source "underterm-$UNDERTERM_VERSION.tar.gz" "underterm-$UNDERTERM_VERSION")"
cd "$SRC"

deps=(xorgproto xtrans libX11 libXext libXft libXrender libxcb imlib2 zlib fontconfig freetype harfbuzz)
for dep in "${deps[@]}"; do
    [ -d "$WORK/stage/$dep/usr" ] \
        || die "underterm: $WORK/stage/$dep missing (build the X11 stack first)"
done
command -v pkg-config >/dev/null 2>&1 || die "underterm: host pkg-config is required"
command -v tic >/dev/null 2>&1 || die "underterm: tic (ncurses-bin) is required"

# Merge the staged dependencies into one prefix so pkg-config can resolve
# their .pc files with a single PKG_CONFIG_SYSROOT_DIR (never host libs).
DEPS="$WORK/underterm-deps"
rm -rf "$DEPS"
mkdir -p "$DEPS"
for dep in "${deps[@]}"; do
    cp -a "$WORK/stage/$dep/." "$DEPS/"
done

export PKG_CONFIG_LIBDIR="$DEPS/usr/lib/pkgconfig:$DEPS/usr/share/pkgconfig"
export PKG_CONFIG_PATH=""
export PKG_CONFIG_SYSROOT_DIR="$DEPS"

make -j"$JOBS" x11 \
    CC="$TARGET-gcc" \
    X11INC="$DEPS/usr/include" \
    X11LIB="$DEPS/usr/lib" \
    LDFLAGS="$LDFLAGS -Wl,-rpath-link,$DEPS/usr/lib"

export TERMINFO="$STAGE/usr/share/terminfo"
mkdir -p "$TERMINFO"
make DESTDIR="$STAGE" \
    PREFIX=/usr \
    MANPREFIX=/usr/share/man \
    install

# The desktop entry and users expect `underterm`; Kelp's single X11 build is
# installed by upstream as `underterm-x11`.
ln -sfn underterm-x11 "$STAGE/usr/bin/underterm"
"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/bin/underterm-x11"

for f in usr/bin/underterm-x11 usr/bin/underterm \
         usr/share/underterm/config usr/share/applications/underterm.desktop \
         usr/share/man/man1/underterm.1; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "underterm: missing $f" >&2; exit 1; }
done
[ -n "$(find "$STAGE/usr/share/terminfo" -type f -print -quit)" ] \
    || { echo "underterm: terminfo was not installed" >&2; exit 1; }
echo "underterm: staged $UNDERTERM_VERSION (underterm-x11)"
