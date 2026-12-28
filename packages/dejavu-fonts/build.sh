#!/usr/bin/env bash
# dejavu-fonts — default font family for the 0.6 X11 desktop and underterm.
# Installs DejaVu TTFs under /usr/share/fonts/dejavu; fontconfig scans that
# directory by default, so no extra conf.d snippets are shipped.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "dejavu-fonts-ttf-$DEJAVU_FONTS_VERSION.tar.bz2" \
    "https://github.com/dejavu-fonts/dejavu-fonts/releases/download/version_${DEJAVU_FONTS_VERSION//./_}/dejavu-fonts-ttf-$DEJAVU_FONTS_VERSION.tar.bz2"
SRC="$(extract_source "dejavu-fonts-ttf-$DEJAVU_FONTS_VERSION.tar.bz2" "dejavu-fonts-ttf-$DEJAVU_FONTS_VERSION")"

mkdir -p "$STAGE/usr/share/fonts/dejavu" "$STAGE/usr/share/licenses/dejavu-fonts"
install -m 0644 "$SRC"/ttf/*.ttf "$STAGE/usr/share/fonts/dejavu/"
install -m 0644 "$SRC/LICENSE" "$STAGE/usr/share/licenses/dejavu-fonts/LICENSE"

for f in usr/share/fonts/dejavu/DejaVuSans.ttf \
         usr/share/fonts/dejavu/DejaVuSansMono.ttf \
         usr/share/fonts/dejavu/DejaVuSansMono-Bold.ttf \
         usr/share/fonts/dejavu/DejaVuSerif.ttf; do
    [ -s "$STAGE/$f" ] || { echo "dejavu-fonts: missing $f" >&2; exit 1; }
done
echo "dejavu-fonts: staged $DEJAVU_FONTS_VERSION ($(find "$STAGE/usr/share/fonts" -name '*.ttf' | wc -l) fonts)"
