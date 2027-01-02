#!/usr/bin/env bash
# kelp-desktop — Kelp Linux X11 session overlay plus the small graphical
# installer front end. Ships the kelp-startx launcher with generated evdev
# input configs and fbdev fallback, the KelpAurora Kelp WM theme and defaults
# for /etc/skel and /root, underterm's DejaVu Mono config, and
# /usr/bin/kelp-install-gui (compiled here against the staged X11/Xft stack).
# Enabled in ALL_PACKAGES and baked into the live ISO.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

# ---------------------------------------------------------- GUI installer
# Keep the GUI linked only to Xlib/Xft/fontconfig/freetype already present in
# the live desktop stack; no toolkit or extra runtime dependency is pulled in.
DEPS_PKGS=(zlib libpng expat freetype fontconfig xorgproto xtrans libXau
    libXdmcp xcb-proto libxcb libX11 libXext libXrender libXft)
DEPS="$WORK/kelp-desktop-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"
[ -f "$ROOT/packages/kelp-desktop/kelp-install-gui.c" ] \
    || { echo "kelp-desktop: missing kelp-install-gui.c" >&2; exit 1; }
mkdir -p "$WORK/build-kelp-desktop"
"$TOOLCHAIN/bin/$TARGET-gcc" $CFLAGS \
    -I"$DEPS/usr/include" \
    -I"$DEPS/usr/include/freetype2" \
    -c "$ROOT/packages/kelp-desktop/kelp-install-gui.c" \
    -o "$WORK/build-kelp-desktop/kelp-install-gui.o"
"$TOOLCHAIN/bin/$TARGET-gcc" \
    "$WORK/build-kelp-desktop/kelp-install-gui.o" \
    -o "$WORK/build-kelp-desktop/kelp-install-gui" \
    -L"$DEPS/usr/lib" $LDFLAGS \
    -Wl,-rpath-link,"$DEPS/usr/lib" \
    -lXft -lXrender -lfontconfig -lfreetype -lX11
install -D -m 0755 "$WORK/build-kelp-desktop/kelp-install-gui" \
    "$STAGE/usr/bin/kelp-install-gui"
"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded \
    "$STAGE/usr/bin/kelp-install-gui"

# -------------------------------------------------------- session defaults
FILES="$ROOT/packages/kelp-desktop/files"
cp -a "$FILES/." "$STAGE/"
chmod 0755 "$STAGE/usr/bin/kelp-startx" "$STAGE/etc/X11/xinit/xinitrc" \
    "$STAGE/etc/skel/.icewm/startup" "$STAGE/usr/share/icewm/startup"
chmod 0644 "$STAGE/usr/share/kelp/xorg-fbdev.conf" \
    "$STAGE/usr/share/kelp/xorg-modesetting.conf" \
    "$STAGE/usr/share/kelp/underterm-config" \
    "$STAGE/etc/skel/.icewm/preferences" \
    "$STAGE/etc/skel/.icewm/menu" \
    "$STAGE/etc/skel/.icewm/keys" \
    "$STAGE/etc/skel/.icewm/theme" \
    "$STAGE/usr/share/icewm/themes/KelpAurora/default.theme"

# The new-user skeleton is the canonical home config; root in the live image
# gets the same Kelp WM defaults and the startx wrapper picks the underterm
# config when root has no ~/.config/underterm/config yet.
mkdir -p "$STAGE/etc/skel/.config/underterm" "$STAGE/root/.icewm"
cp -a "$STAGE/usr/share/kelp/underterm-config" \
    "$STAGE/etc/skel/.config/underterm/config"
cp -a "$STAGE/etc/skel/.icewm/." "$STAGE/root/.icewm/"
chmod 0644 "$STAGE/etc/skel/.config/underterm/config" \
    "$STAGE/etc/skel/.icewm/preferences" "$STAGE/etc/skel/.icewm/menu" \
    "$STAGE/etc/skel/.icewm/keys" "$STAGE/etc/skel/.icewm/theme" \
    "$STAGE/root/.icewm/preferences" "$STAGE/root/.icewm/menu" \
    "$STAGE/root/.icewm/keys" "$STAGE/root/.icewm/theme"
chmod 0755 "$STAGE/root/.icewm/startup"

for f in usr/bin/kelp-startx usr/bin/kelp-install-gui \
         usr/share/icewm/themes/KelpAurora/default.theme \
         etc/X11/xinit/xinitrc \
         usr/share/kelp/xorg-fbdev.conf usr/share/kelp/xorg-modesetting.conf \
         usr/share/kelp/underterm-config \
         etc/skel/.config/underterm/config etc/skel/.icewm/preferences \
         etc/skel/.icewm/menu etc/skel/.icewm/keys etc/skel/.icewm/theme \
         etc/skel/.icewm/startup \
         root/.icewm/preferences root/.icewm/menu root/.icewm/keys \
         root/.icewm/theme root/.icewm/startup usr/share/icewm/startup; do
    [ -s "$STAGE/$f" ] || { echo "kelp-desktop: missing $f" >&2; exit 1; }
done
[ -x "$STAGE/usr/bin/kelp-install-gui" ] \
    || { echo "kelp-desktop: kelp-install-gui is not executable" >&2; exit 1; }
echo "kelp-desktop: staged session defaults ($(find "$STAGE" -type f | wc -l) files)"
