#!/usr/bin/env bash
# afetch — tiny C99 fetch tool. Plain Makefile build; pthread is part of
# glibc on Kelp (>= 2.34), so the Makefile's -lpthread is neutralised.
# Opt-in package: not part of the live ISO or default Kelp WM session.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "afetch-$AFETCH_VERSION.tar.gz" \
    "https://github.com/13-CF/afetch/archive/refs/tags/V$AFETCH_VERSION.tar.gz"
SRC="$(extract_source "afetch-$AFETCH_VERSION.tar.gz" "afetch-$AFETCH_VERSION")"
cd "$SRC"

make -j"$JOBS" \
    CC="$TARGET-gcc" \
    CFLAGS="-O3 -std=c99 -Wall -Wextra" \
    LDFLAGS="" \
    PREFIX=/usr \
    DESTDIR="$STAGE" \
    install

"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/bin/afetch"
[ -x "$STAGE/usr/bin/afetch" ] || die "afetch: missing binary"
echo "afetch: staged $AFETCH_VERSION"
