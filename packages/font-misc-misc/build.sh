#!/usr/bin/env bash
# font-misc-misc — minimal subset of the X.Org misc fixed core fonts.
# kelp-wm is built without Xft; its titlebar, menus, taskbar, clock and quick
# switch use the X server's core fonts, and Xorg itself needs the "cursor"
# font. Four Latin-1 PCFs plus fonts.dir/fonts.alias are enough; the other
# ~300 misc bitmap fonts would only add disk and RAM for no desktop benefit.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

SRC="$ROOT/packages/font-misc-misc"
[ -n "${STAGE:-}" ] || die "font-misc-misc: STAGE is not set"
cp -a "$SRC/files/." "$STAGE/"
install -D -m 0644 "$SRC/LICENSE" \
    "$STAGE/usr/share/licenses/font-misc-misc/LICENSE"

for f in fonts.dir fonts.alias \
         6x13-ISO8859-1.pcf.gz 7x13-ISO8859-1.pcf.gz \
         7x13B-ISO8859-1.pcf.gz 9x15B-ISO8859-1.pcf.gz cursor.pcf.gz; do
    [ -s "$STAGE/usr/share/fonts/misc/$f" ] \
        || { echo "font-misc-misc: missing $f" >&2; exit 1; }
done
echo "font-misc-misc: staged core fonts ($(du -sh "$STAGE/usr/share/fonts/misc" | cut -f1))"
