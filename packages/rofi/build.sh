#!/usr/bin/env bash
# rofi — X11 application launcher/window switcher. Opt-in package: not
# installed in the live ISO or default Kelp WM session. Built X11/XCB-only
# (no Wayland, IMDKit or libcheck), with the bundled libnkutils git-version
# helper skipped so no native GLib tools are needed. The bash-only
# rofi-theme-selector is not shipped; rofi-sensible-terminal is made POSIX
# /bin/sh and taught about underterm.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "rofi-$ROFI_VERSION.tar.xz" \
    "https://github.com/davatorium/rofi/releases/download/$ROFI_VERSION/rofi-$ROFI_VERSION.tar.xz"
SRC="$(extract_source "rofi-$ROFI_VERSION.tar.xz" "rofi-$ROFI_VERSION")"

for tool in meson ninja pkg-config flex bison glib-compile-resources; do
    command -v "$tool" >/dev/null 2>&1 || die "rofi: missing build tool $tool"
done

# Skip the bundled libnkutils native git-version executable (it needs a
# native GLib build) and omit the git version string from rofi's --version.
if grep -Fqx "header_conf.set('USE_NK_GIT_VERSION', true)" "$SRC/meson.build"; then
    sed -i "s|header_conf.set('USE_NK_GIT_VERSION', true)|header_conf.set('USE_NK_GIT_VERSION', false)|" "$SRC/meson.build"
fi
grep -Fqx "header_conf.set('USE_NK_GIT_VERSION', false)" "$SRC/meson.build" \
    || die "rofi: USE_NK_GIT_VERSION patch not applied"
if grep -Fqx "    'git-work-tree=@0@'.format(meson.project_source_root())," "$SRC/meson.build"; then
    sed -i "s|'git-work-tree=@0@'.format(meson.project_source_root()),|'git-work-tree=',|" "$SRC/meson.build"
fi
grep -Fqx "    'git-work-tree='," "$SRC/meson.build" \
    || die "rofi: git-work-tree patch not applied"

# Kelp ships no bash. The script uses only POSIX sh syntax, and underterm is
# the default terminal.
SENSIBLE="$SRC/script/rofi-sensible-terminal"
if [ "$(head -n 1 "$SENSIBLE")" = '#!/usr/bin/env bash' ]; then
    sed -i '1s|^#!/usr/bin/env bash$|#!/bin/sh|' "$SENSIBLE"
fi
[ "$(head -n 1 "$SENSIBLE")" = '#!/bin/sh' ] \
    || die "rofi: rofi-sensible-terminal shebang not patched"
if ! grep -Fq 'underterm' "$SENSIBLE"; then
    sed -i 's/ st terminology / st underterm terminology /' "$SENSIBLE"
fi
grep -Fq 'underterm' "$SENSIBLE" \
    || die "rofi: rofi-sensible-terminal underterm entry not patched"

DEPS="$WORK/rofi-deps"
stage_deps_prefix "$DEPS" \
    zlib libpng pcre2 libffi glib expat pixman \
    xorgproto xtrans libXau libXdmcp xcb-proto libxcb \
    libX11 libXext libXrender freetype fontconfig \
    harfbuzz fribidi cairo pango gdk-pixbuf \
    xcb-util xcb-util-wm xcb-util-keysyms xcb-util-renderutil \
    xcb-util-image xcb-util-cursor startup-notification libxkbcommon

CROSS="$WORK/rofi-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
ar = '$TARGET-ar'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-I$DEPS/usr/include']
c_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']

[properties]
sys_root = '$DEPS'

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-rofi"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --sysconfdir=/etc \
    --buildtype=release \
    --default-library=shared \
    -Dwayland=disabled \
    -Dxcb=enabled \
    -Dimdkit=false \
    -Dcheck=disabled
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

# rofi-theme-selector requires bash arrays and [[ ]]; drop its script,
# desktop entry and man page.
rm -f "$STAGE/usr/bin/rofi-theme-selector" \
      "$STAGE/usr/share/applications/rofi-theme-selector.desktop" \
      "$STAGE/usr/share/man/man1/rofi-theme-selector.1"
for f in usr/bin/rofi-theme-selector \
         usr/share/applications/rofi-theme-selector.desktop \
         usr/share/man/man1/rofi-theme-selector.1; do
    [ ! -e "$STAGE/$f" ] || { echo "rofi: $f was not removed" >&2; exit 1; }
done

rm -rf "$STAGE/usr/share/doc"
rm -f "$STAGE"/usr/lib/*.la
chmod 755 "$STAGE/usr/bin/rofi-sensible-terminal"

# rofi.desktop's upstream Exec=rofi -show lacks a mode argument; default it
# to the application launcher.
sed -i 's/^Exec=rofi -show$/Exec=rofi -show drun/' \
    "$STAGE/usr/share/applications/rofi.desktop"
grep -qx 'Exec=rofi -show drun' "$STAGE/usr/share/applications/rofi.desktop" \
    || { echo "rofi: desktop Exec patch failed" >&2; exit 1; }

"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/rofi"
[ -x "$STAGE/usr/bin/rofi-sensible-terminal" ] \
    || { echo "rofi: rofi-sensible-terminal not executable" >&2; exit 1; }
[ "$(head -n 1 "$STAGE/usr/bin/rofi-sensible-terminal")" = '#!/bin/sh' ] \
    || { echo "rofi: rofi-sensible-terminal is not a /bin/sh script" >&2; exit 1; }
grep -Fq 'underterm' "$STAGE/usr/bin/rofi-sensible-terminal" \
    || { echo "rofi: rofi-sensible-terminal lacks underterm" >&2; exit 1; }
for f in usr/bin/rofi usr/bin/rofi-sensible-terminal \
         usr/share/applications/rofi.desktop \
         usr/share/icons/hicolor/scalable/apps/rofi.svg \
         usr/share/rofi/themes/dmenu.rasi \
         usr/share/man/man1/rofi.1 \
         usr/include/rofi/mode.h usr/lib/pkgconfig/rofi.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "rofi: missing $f" >&2; exit 1; }
done
echo "rofi: staged $ROFI_VERSION"
