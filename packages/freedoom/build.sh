#!/usr/bin/env bash
# freedoom — freely licensed Doom-compatible IWADs for doomgeneric (and any
# other Doom port). Data-only package: ships the two WADs and the license,
# not the manuals, PDFs or level-editor/credits extras from the zip.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

archive="freedoom-$FREEDOOM_VERSION.zip"
fetch_source "$archive" \
    "https://github.com/freedoom/freedoom/releases/download/v$FREEDOOM_VERSION/$archive"

python3 - "$SOURCES/$archive" "$STAGE/usr/share/doom" \
    "$STAGE/usr/share/licenses/freedoom" "$FREEDOOM_VERSION" <<'PY'
import os, sys, zipfile

archive, doom_dir, lic_dir, version = sys.argv[1:5]
prefix = f"freedoom-{version}/"
want = {
    "freedoom1.wad": os.path.join(doom_dir, "freedoom1.wad"),
    "freedoom2.wad": os.path.join(doom_dir, "freedoom2.wad"),
    "COPYING.txt": os.path.join(lic_dir, "COPYING.txt"),
    "CREDITS.txt": os.path.join(lic_dir, "CREDITS.txt"),
    "CREDITS-MUSIC.txt": os.path.join(lic_dir, "CREDITS-MUSIC.txt"),
}
os.makedirs(doom_dir, exist_ok=True)
os.makedirs(lic_dir, exist_ok=True)
with zipfile.ZipFile(archive) as zf:
    names = set(zf.namelist())
    for member, dest in want.items():
        src = prefix + member
        if src not in names:
            sys.exit(f"freedoom: {src} missing from archive")
        with zf.open(src) as fin, open(dest, "wb") as fout:
            fout.write(fin.read())
        os.chmod(dest, 0o644)
PY

for f in usr/share/doom/freedoom1.wad usr/share/doom/freedoom2.wad; do
    [ -s "$STAGE/$f" ] || { echo "freedoom: missing $f" >&2; exit 1; }
done
# WAD signature check: every IWAD starts with "IWAD".
for f in freedoom1.wad freedoom2.wad; do
    [ "$(head -c 4 "$STAGE/usr/share/doom/$f")" = "IWAD" ] \
        || { echo "freedoom: $f is not a valid IWAD" >&2; exit 1; }
done
echo "freedoom: staged $FREEDOOM_VERSION ($(du -sh "$STAGE/usr/share/doom" | cut -f1) WADs)"
