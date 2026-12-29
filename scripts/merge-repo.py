#!/usr/bin/env python3
"""Merge a freshly built Kelp repository into an existing pkg-repo checkout.

New entries win when both repositories provide the same package name. Other
packages already in the destination repository (for example the separately
built firefox package) are preserved, and replaced archive versions are
removed. The destination index.json is regenerated from the merged entries.

Usage: merge-repo.py DEST_REPO NEW_REPO
"""
import datetime
import json
import pathlib
import shutil
import sys


def load_index(repo: pathlib.Path) -> dict:
    index = repo / "index.json"
    if not index.is_file():
        return {}
    return json.loads(index.read_text(encoding="utf-8"))


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: merge-repo.py DEST_REPO NEW_REPO", file=sys.stderr)
        return 2
    dest = pathlib.Path(sys.argv[1])
    src = pathlib.Path(sys.argv[2])
    new_index = load_index(src)
    if not (src / "index.json").is_file():
        print(f"merge-repo: {src}/index.json is missing", file=sys.stderr)
        return 1
    old_index = load_index(dest)
    old_packages = {p["name"]: p for p in old_index.get("packages", [])}
    new_packages = {p["name"]: p for p in new_index.get("packages", [])}
    dest.mkdir(parents=True, exist_ok=True)

    for name, package in new_packages.items():
        source = src / package["path"]
        if not source.is_file():
            print(f"merge-repo: missing archive {source}", file=sys.stderr)
            return 1
        target = dest / package["path"]
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
        previous = old_packages.get(name)
        if previous and previous.get("path") != package["path"]:
            stale = dest / previous["path"]
            try:
                stale.resolve().relative_to(dest.resolve())
            except ValueError:
                stale = None
            if stale is not None and stale.is_file():
                stale.unlink()

    merged = {**old_packages, **new_packages}
    now = (
        datetime.datetime.now(datetime.timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z")
    )
    output = {
        "format": old_index.get("format", new_index.get("format", 1)),
        "arch": old_index.get("arch", new_index.get("arch", "x86_64")),
        "generated": now,
        "packages": [merged[name] for name in sorted(merged)],
    }
    (dest / "index.json").write_text(json.dumps(output, indent=2) + "\n", encoding="utf-8")
    print(f"repository now has {len(merged)} packages (merged {len(new_packages)})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
