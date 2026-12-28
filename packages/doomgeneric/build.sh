#!/usr/bin/env bash
# doomgeneric — Doom source port with the bare Linux VT backend: draws to
# /dev/fb0 and reads keyboards directly from /dev/input/event*, so it runs
# on the base live console without X11, SDL or any audio server. Game data
# is a separate optional package (freedoom); the wrapper points at it.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

# The upstream checkout has no release tarballs; pin a commit archive.
TARBALL="doomgeneric-$DOOMGENERIC_REV.tar.gz"
fetch_source "$TARBALL" \
    "https://github.com/ozkl/doomgeneric/archive/$DOOMGENERIC_REV.tar.gz"
SRC="$(extract_source "$TARBALL" "doomgeneric-$DOOMGENERIC_REV")"
cd "$SRC/doomgeneric"

# Build only the Linux VT backend. The Makefile defaults to clang and
# debug flags; pass the full flag set on the command line so the cross
# compiler and Kelp's -O3 baseline win.
make -f Makefile.linuxvt -j"$JOBS" \
    CC="$TARGET-gcc" \
    CFLAGS="$CFLAGS -Wall -DNORMALUNIX -DLINUX -DSNDSERV -D_DEFAULT_SOURCE" \
    LDFLAGS="$LDFLAGS -Wl,--gc-sections" \
    OBJDIR="$WORK/build-doomgeneric" \
    OUTPUT="$WORK/doomgeneric"

install -D -m 0755 "$WORK/doomgeneric" "$STAGE/usr/bin/doomgeneric"
"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/bin/doomgeneric"

# Friendly launcher; the engine itself still accepts its normal arguments
# (set KELP_DOOM_IWAD to use a different WAD).
install -D -m 0755 "$ROOT/packages/doomgeneric/doom" "$STAGE/usr/bin/doom"
[ -x "$STAGE/usr/bin/doomgeneric" ] || { echo "doomgeneric: missing binary" >&2; exit 1; }
echo "doomgeneric: staged $DOOMGENERIC_VERSION (linuxvt backend)"
