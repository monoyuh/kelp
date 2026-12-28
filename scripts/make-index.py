#!/usr/bin/env python3
"""Generate a dive repository index.json from .entries/*.json.

Usage: make-index.py REPO_DIR
"""
import datetime
import json
import pathlib
import sys


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: make-index.py REPO_DIR", file=sys.stderr)
        return 2
    repo = pathlib.Path(sys.argv[1])
    entries_dir = repo / ".entries"
    packages = []
    if entries_dir.is_dir():
        for path in sorted(entries_dir.glob("*.json")):
            packages.append(json.loads(path.read_text()))
    packages.sort(key=lambda p: p["name"])
    index = {
        "format": 1,
        "arch": "x86_64",
        "generated": datetime.datetime.now(datetime.timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z"),
        "packages": packages,
    }
    out = repo / "index.json"
    out.write_text(json.dumps(index, indent=2) + "\n")
    print(f"index: {len(packages)} packages -> {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
