#!/usr/bin/env bash
# kelp-desktop — 0.6 X11 session configuration overlay. Pure files (no
# compile): startx wrapper with generated evdev input configs and fbdev
# fallback, IceWM defaults for /etc/skel and underterm's DejaVu Mono config.
# Enabled in ALL_PACKAGES and baked into the live ISO.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

FILES="$ROOT/packages/kelp-desktop/files"
cp -a "$FILES/." "$STAGE/"
chmod 0755 "$STAGE/usr/bin/kelp-startx" "$STAGE/etc/X11/xinit/xinitrc" \
    "$STAGE/etc/skel/.icewm/startup" "$STAGE/usr/share/icewm/startup"
chmod 0644 "$STAGE/usr/share/kelp/xorg-fbdev.conf" \
    "$STAGE/usr/share/kelp/xorg-modesetting.conf" \
    "$STAGE/usr/share/kelp/underterm-config"

# The new-user skeleton is the canonical home config; root in the live image
# gets the same IceWM defaults and the startx wrapper picks the underterm
# config when root has no ~/.config/underterm/config yet.
mkdir -p "$STAGE/etc/skel/.config/underterm" "$STAGE/root/.icewm"
cp -a "$STAGE/usr/share/kelp/underterm-config" \
    "$STAGE/etc/skel/.config/underterm/config"
cp -a "$STAGE/etc/skel/.icewm/." "$STAGE/root/.icewm/"
chmod 0644 "$STAGE/etc/skel/.config/underterm/config" \
    "$STAGE/etc/skel/.icewm/preferences" "$STAGE/etc/skel/.icewm/menu" \
    "$STAGE/root/.icewm/preferences" "$STAGE/root/.icewm/menu"
chmod 0755 "$STAGE/root/.icewm/startup"

for f in usr/bin/kelp-startx etc/X11/xinit/xinitrc \
         usr/share/kelp/xorg-fbdev.conf usr/share/kelp/xorg-modesetting.conf \
         usr/share/kelp/underterm-config \
         etc/skel/.config/underterm/config etc/skel/.icewm/preferences \
         etc/skel/.icewm/menu etc/skel/.icewm/startup \
         root/.icewm/startup usr/share/icewm/startup; do
    [ -s "$STAGE/$f" ] || { echo "kelp-desktop: missing $f" >&2; exit 1; }
done
echo "kelp-desktop: staged session defaults ($(find "$STAGE" -type f | wc -l) files)"
