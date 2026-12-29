#!/usr/bin/env bash
# Extract packages from a published Kelp repository into per-package stage
# trees under build/work/stage/<name>. Lets a single large recipe (Firefox)
# build against published binary dependencies without rebuilding the stack.
#
# Usage: stage-repo.sh REPO_DIR PACKAGE...
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

repo="${1:-}"
[ -n "$repo" ] || die "usage: stage-repo.sh REPO_DIR PACKAGE..."
shift
[ "$#" -gt 0 ] || die "stage-repo: no packages requested"
index="$repo/index.json"
[ -f "$index" ] || die "stage-repo: missing $index"

for pkg in "$@"; do
    info="$(python3 - "$index" "$pkg" <<'PY'
import json
import sys

index = json.load(open(sys.argv[1], encoding="utf-8"))
for pkg in index.get("packages", []):
    if pkg.get("name") == sys.argv[2]:
        print(pkg["path"])
        print(pkg["sha256"])
        break
else:
    raise SystemExit(1)
PY
)" || die "stage-repo: package '$pkg' not found in $index"
    rel="$(printf '%s\n' "$info" | sed -n '1p')"
    expected="$(printf '%s\n' "$info" | sed -n '2p')"
    archive="$repo/$rel"
    [ -f "$archive" ] || die "stage-repo: missing archive $archive"
    got="$(sha256sum "$archive" | awk '{print $1}')"
    [ "$got" = "$expected" ] \
        || die "stage-repo: checksum mismatch for $pkg ($rel)"
    dest="$WORK/stage/$pkg"
    rm -rf "$dest"
    mkdir -p "$dest"
    zstd -q -dc "$archive" | tar -xf - -C "$dest"
done
