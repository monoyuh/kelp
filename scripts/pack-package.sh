#!/usr/bin/env bash
# Pack a staged package tree into a reproducible .prg archive and record its
# metadata for the repository index.
#
# Usage: pack-package.sh NAME VERSION DESCRIPTION LICENSE DEPENDS STAGE_DIR
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

name="$1" version="$2" description="$3" license="$4" depends="$5" stage="$6"
[ -d "$stage" ] || die "pack-package: $stage is not a directory"
[ -n "$(ls -A "$stage")" ] || die "pack-package: $name produced an empty stage"

mkdir -p "$REPO_OUT/$ARCH" "$REPO_OUT/.entries"
archive="$REPO_OUT/$ARCH/$name-$version.prg"

# Deterministic tar stream (sorted, fixed mtime/ownership) compressed with
# zstd. The .prg layout is exactly this: a zstd-compressed tar archive.
(cd "$stage" && tar --sort=name --mtime='@0' --owner=0 --group=0 \
    --numeric-owner --format=gnu -cf - .) \
    | zstd -T0 -19 -q -f -o "$archive"

sha=$(sha256sum "$archive" | awk '{print $1}')
package_size=$(stat -c %s "$archive")
installed_size=$(find "$stage" -type f -printf '%s\n' | awk '{s += $1} END {print s + 0}')

PACK_NAME="$name" PACK_VERSION="$version" PACK_DESCRIPTION="$description" \
PACK_LICENSE="$license" PACK_DEPENDS="$depends" PACK_SHA="$sha" \
PACK_SIZE="$package_size" PACK_INSTALLED="$installed_size" \
PACK_PATH="$ARCH/$name-$version.prg" \
python3 - "$REPO_OUT/.entries/$name.json" <<'PY'
import json
import os
import sys

entry = {
    "name": os.environ["PACK_NAME"],
    "version": os.environ["PACK_VERSION"],
    "description": os.environ["PACK_DESCRIPTION"],
    "license": os.environ["PACK_LICENSE"],
    "depends": os.environ["PACK_DEPENDS"].split(),
    "installed_size": int(os.environ["PACK_INSTALLED"]),
    "package_size": int(os.environ["PACK_SIZE"]),
    "sha256": os.environ["PACK_SHA"],
    "path": os.environ["PACK_PATH"],
}
with open(sys.argv[1], "w") as f:
    json.dump(entry, f, indent=2)
    f.write("\n")
PY

log "Packed $name-$version.prg ($(numfmt --to=iec "$package_size" 2>/dev/null || echo "$package_size B") compressed, $(numfmt --to=iec "$installed_size" 2>/dev/null || echo "$installed_size B") installed)"
