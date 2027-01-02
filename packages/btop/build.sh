#!/usr/bin/env bash
# btop — C++23 system monitor. Built with its plain Makefile using the Kelp
# cross g++ and -O3. GPU/ROCm probing is disabled (no extra runtime deps and
# no build-time downloads); themes, icon and desktop entry are installed.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "btop-$BTOP_VERSION.tar.gz" \
    "https://github.com/aristocratos/btop/archive/refs/tags/v$BTOP_VERSION.tar.gz"
SRC="$(extract_source "btop-$BTOP_VERSION.tar.gz" "btop-$BTOP_VERSION")"
cd "$SRC"

make -j"$JOBS" \
    CXX="$TARGET-g++" \
    PLATFORM=linux \
    ARCH=x86_64 \
    GPU_SUPPORT=false \
    STRIP=true \
    CXXFLAGS="-O3 -pipe" \
    OPTFLAGS="-O3" \
    LDFLAGS=""
make \
    CXX="$TARGET-g++" \
    PLATFORM=linux \
    ARCH=x86_64 \
    GPU_SUPPORT=false \
    PREFIX=/usr \
    DESTDIR="$STAGE" \
    install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/bin/btop"
for f in usr/bin/btop usr/share/btop/themes usr/share/applications/btop.desktop \
         usr/share/icons/hicolor/48x48/apps/btop.png; do
    [ -e "$STAGE/$f" ] || { echo "btop: missing $f" >&2; exit 1; }
done
echo "btop: staged $BTOP_VERSION"
