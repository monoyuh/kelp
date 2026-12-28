#!/usr/bin/env bash
# xkeyboard-config — XKB rules/symbols/keycodes/types installed under
# /usr/share/xkeyboard-config-2 with the legacy /usr/share/X11/xkb symlink.
# Meson-only upstream; needs python3 and perl at build time. Staged for the
# 0.6 X11 stack, not yet in ALL_PACKAGES.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "xkeyboard-config-$XKEYBOARD_CONFIG_VERSION.tar.xz" \
    "https://www.x.org/releases/individual/data/xkeyboard-config/xkeyboard-config-$XKEYBOARD_CONFIG_VERSION.tar.xz"
SRC="$(extract_source "xkeyboard-config-$XKEYBOARD_CONFIG_VERSION.tar.xz" "xkeyboard-config-$XKEYBOARD_CONFIG_VERSION")"

for tool in meson ninja python3 perl; do
    command -v "$tool" >/dev/null 2>&1 || die "xkeyboard-config: missing build tool $tool"
done

DEPS="$WORK/xkeyboard-config-deps"
rm -rf "$DEPS"; mkdir -p "$DEPS"
CROSS="$WORK/xkeyboard-config-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-xkeyboard-config"
rm -rf "$BUILDDIR"
# Data-only package: the compiler is never invoked, but Meson still wants a
# cross file so it treats the build as cross and skips host-only tests.
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --datadir=share \
    --buildtype=plain \
    -Dnls=false \
    -Dnon-latin-layouts-list=false \
    -Dcompat-rules=true
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/locale"
[ -f "$STAGE/usr/share/xkeyboard-config-2/rules/evdev" ] \
    || { echo "xkeyboard-config: missing rules/evdev" >&2; exit 1; }
[ -f "$STAGE/usr/share/xkeyboard-config-2/symbols/us" ] \
    || { echo "xkeyboard-config: missing symbols/us" >&2; exit 1; }
[ -L "$STAGE/usr/share/X11/xkb" ] \
    || { echo "xkeyboard-config: missing /usr/share/X11/xkb symlink" >&2; exit 1; }
echo "xkeyboard-config: staged $XKEYBOARD_CONFIG_VERSION"
