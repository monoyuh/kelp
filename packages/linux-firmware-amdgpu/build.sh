#!/usr/bin/env bash
# linux-firmware-amdgpu — Polaris firmware blobs for the amdgpu kernel
# module, pinned to a linux-firmware commit and verified against the
# per-file SHA-256 manifest in files.sha256.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

MANIFEST="$ROOT/packages/linux-firmware-amdgpu/files.sha256"
CACHE="$SOURCES/linux-firmware-amdgpu"
BASE_URL="https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/amdgpu"
# Pinned commit for the linux-firmware 20261224 tag; never fetch a moving tree.
REV="943d364590d7e386d99efb75146b21bb4b91beaa"
mkdir -p "$CACHE" "$STAGE/lib/firmware/amdgpu"

count=0
while read -r sha name; do
    [ -n "${name:-}" ] || continue
    case "$name" in \#*) continue ;; esac
    count=$((count + 1))
    dest="$CACHE/$name"
    if [ -s "$dest" ] \
        && [ "$(sha256sum "$dest" | awk '{print $1}')" = "$sha" ]; then
        :
    else
        rm -f "$dest" "$dest.part"
        log "Fetching amdgpu firmware $name"
        curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 20 \
            --speed-limit 1024 --speed-time 60 --max-time 300 \
            -o "$dest.part" "$BASE_URL/$name?h=$REV"
        got=$(sha256sum "$dest.part" | awk '{print $1}')
        if [ "$got" != "$sha" ]; then
            rm -f "$dest.part"
            die "firmware checksum mismatch for $name"
        fi
        mv "$dest.part" "$dest"
    fi
done < "$MANIFEST"

[ "$count" -gt 0 ] || die "linux-firmware-amdgpu: manifest is empty"
# Install exactly the manifest set, never stale extras.
rm -rf "$STAGE/lib/firmware/amdgpu"
mkdir -p "$STAGE/lib/firmware/amdgpu"
while read -r sha name; do
    [ -n "${name:-}" ] || continue
    case "$name" in \#*) continue ;; esac
    install -m 0644 "$CACHE/$name" "$STAGE/lib/firmware/amdgpu/$name"
done < "$MANIFEST"

installed=$(find "$STAGE/lib/firmware/amdgpu" -type f | wc -l)
[ "$installed" -eq "$count" ] \
    || die "linux-firmware-amdgpu: installed $installed of $count blobs"
echo "linux-firmware-amdgpu: staged $count blobs ($REV)"
