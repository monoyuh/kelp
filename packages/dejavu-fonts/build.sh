#!/usr/bin/env bash
# dejavu-fonts — default font family for the 0.6 X11 desktop and underterm.
# Installs a trimmed DejaVu set (Sans family, Sans Mono regular/bold and
# Serif regular/bold) under /usr/share/fonts/dejavu; fontconfig scans that
# directory by default, so no extra conf.d snippets are shipped.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "dejavu-fonts-ttf-$DEJAVU_FONTS_VERSION.tar.bz2" \
    "https://github.com/dejavu-fonts/dejavu-fonts/releases/download/version_${DEJAVU_FONTS_VERSION//./_}/dejavu-fonts-ttf-$DEJAVU_FONTS_VERSION.tar.bz2"
SRC="$(extract_source "dejavu-fonts-ttf-$DEJAVU_FONTS_VERSION.tar.bz2" "dejavu-fonts-ttf-$DEJAVU_FONTS_VERSION")"

fonts=(
    DejaVuSans.ttf
    DejaVuSans-Bold.ttf
    DejaVuSans-Oblique.ttf
    DejaVuSans-BoldOblique.ttf
    DejaVuSansMono.ttf
    DejaVuSansMono-Bold.ttf
    DejaVuSerif.ttf
    DejaVuSerif-Bold.ttf
)
mkdir -p "$STAGE/usr/share/fonts/dejavu" "$STAGE/usr/share/licenses/dejavu-fonts"
for font in "${fonts[@]}"; do
    install -m 0644 "$SRC/ttf/$font" "$STAGE/usr/share/fonts/dejavu/$font"
done
install -m 0644 "$SRC/LICENSE" "$STAGE/usr/share/licenses/dejavu-fonts/LICENSE"

for font in "${fonts[@]}"; do
    [ -s "$STAGE/usr/share/fonts/dejavu/$font" ] \
        || { echo "dejavu-fonts: missing $font" >&2; exit 1; }
done
count=$(find "$STAGE/usr/share/fonts" -name '*.ttf' | wc -l)
[ "$count" -eq "${#fonts[@]}" ] \
    || { echo "dejavu-fonts: expected ${#fonts[@]} fonts, found $count" >&2; exit 1; }
echo "dejavu-fonts: staged $DEJAVU_FONTS_VERSION ($count fonts)"
