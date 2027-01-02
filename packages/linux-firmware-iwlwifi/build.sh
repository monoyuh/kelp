#!/usr/bin/env bash
# linux-firmware-iwlwifi — Intel Wi-Fi firmware blobs for the iwlwifi
# kernel module family, pinned to a linux-firmware commit and verified
# against the per-file SHA-256 manifest in files.sha256.
#
# The kernel requests plain root names (iwlwifi-*.ucode / iwlwifi-*.pnvm),
# while upstream stores them under intel/iwlwifi/ behind root symlinks.
# Install the verified blobs flat in /lib/firmware/ so no symlink traversal
# is needed in the initramfs rootfs.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

MANIFEST="$ROOT/packages/linux-firmware-iwlwifi/files.sha256"
CACHE="$SOURCES/linux-firmware-iwlwifi"
BASE_URL="https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/intel/iwlwifi"
# Pinned commit for the linux-firmware 20261224 tag; never fetch a moving tree.
REV="943d364590d7e386d99efb75146b21bb4b91beaa"
mkdir -p "$CACHE" "$STAGE/lib/firmware"

count=0
while read -r sha name; do
    case "$sha" in \#*) continue ;; esac
    [ -n "${name:-}" ] || continue
    count=$((count + 1))
    dest="$CACHE/$name"
    if [ -s "$dest" ] \
        && [ "$(sha256sum "$dest" | awk '{print $1}')" = "$sha" ]; then
        :
    else
        rm -f "$dest" "$dest.part"
        log "Fetching iwlwifi firmware $name"
        curl -fsSL --retry 6 --retry-delay 3 --connect-timeout 20 \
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

[ "$count" -gt 0 ] || die "linux-firmware-iwlwifi: manifest is empty"
# Install exactly the manifest set, never stale extras.
find "$STAGE/lib/firmware" -maxdepth 1 \
    \( -name 'iwlwifi-*.ucode' -o -name 'iwlwifi-*.pnvm' \) -delete
while read -r sha name; do
    case "$sha" in \#*) continue ;; esac
    [ -n "${name:-}" ] || continue
    install -m 0644 "$CACHE/$name" "$STAGE/lib/firmware/$name"
done < "$MANIFEST"

installed=$(find "$STAGE/lib/firmware" -maxdepth 1 -type f \
    \( -name 'iwlwifi-*.ucode' -o -name 'iwlwifi-*.pnvm' \) | wc -l)
[ "$installed" -eq "$count" ] \
    || die "linux-firmware-iwlwifi: installed $installed of $count blobs"
echo "linux-firmware-iwlwifi: staged $count blobs ($REV)"
