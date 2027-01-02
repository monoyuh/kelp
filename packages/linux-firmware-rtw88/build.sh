#!/usr/bin/env bash
# linux-firmware-rtw88 — Realtek RTL8822BU firmware for the rtw88 driver.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

MANIFEST="$ROOT/packages/linux-firmware-rtw88/files.sha256"
CACHE="$SOURCES/linux-firmware-rtw88"
REV="9a2a3333228a853a6e1f0fbb4ce0176335c337df"
BASE_URL="https://raw.githubusercontent.com/external-mirrors/linux-firmware/$REV/rtw88"
mkdir -p "$CACHE" "$STAGE/lib/firmware/rtw88"

while read -r sha name; do
    case "$sha" in \#*) continue ;; esac
    [ -n "${name:-}" ] || continue
    dest="$CACHE/$name"
    if [ -s "$dest" ] \
        && [ "$(sha256sum "$dest" | awk '{print $1}')" = "$sha" ]; then
        :
    else
        rm -f "$dest" "$dest.part"
        log "Fetching rtw88 firmware $name"
        curl -fsSL --retry 6 --retry-delay 3 --connect-timeout 20 \
            --speed-limit 1024 --speed-time 60 --max-time 300 \
            -o "$dest.part" "$BASE_URL/$name"
        got=$(sha256sum "$dest.part" | awk '{print $1}')
        if [ "$got" != "$sha" ]; then
            rm -f "$dest.part"
            die "firmware checksum mismatch for $name"
        fi
        mv "$dest.part" "$dest"
    fi
    install -m 0644 "$dest" "$STAGE/lib/firmware/rtw88/$name"
done < "$MANIFEST"

[ -s "$STAGE/lib/firmware/rtw88/rtw8822b_fw.bin" ] \
    || die "linux-firmware-rtw88: missing RTL8822BU firmware"
echo "linux-firmware-rtw88: staged RTL8822BU firmware ($REV)"
