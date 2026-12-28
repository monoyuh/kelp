# Packaging guide

Every package is a directory under `packages/<name>/` with two files:

```
packages/<name>/meta.env      metadata (version, description, license, depends)
packages/<name>/build.sh      builds the staged file tree
```

The build runs on a Linux host with the Kelp cross toolchain in
`build/toolchain`; users never compile anything, CI builds `.prg` binaries.

## `meta.env`

Sourced as shell by `scripts/build-packages.sh`. Variables from
`config/versions.env` are available (`$BUSYBOX_VERSION`, `$KELP_VERSION`,
…).

```sh
PKG_VERSION="$MYAPP_VERSION"       # required
PKG_DESCRIPTION="Short summary"   # shown by dive search/info
PKG_LICENSE="MIT"
PKG_DEPENDS="glibc busybox"        # space-separated, optional
```

Dependencies can carry version constraints: `PKG_DEPENDS="glibc>=2.44
busybox>=1.38.0"`. Supported operators are `>=`, `<=`, `=`, `>`, `<`. The
index format (`index.json` format 1) stores the list verbatim, so `dive` can
enforce the constraint during resolution.

Version strings are compared with a dpkg-style ordering
(`1.10 > 1.9`, `1.0~rc1 < 1.0`, optional `epoch:` prefix). `upgrade` only
moves forward.

## `build.sh`

Runs with `set -euo pipefail`, `ROOT` pointing at the repository and these
variables exported:

| Variable | Meaning |
| --- | --- |
| `STAGE` | empty directory to fill with the package's files under `/` (e.g. `$STAGE/usr/bin/app`) |
| `PKG_NAME`, `PKG_VERSION` | package identity |
| `TOOLCHAIN` | `build/toolchain` (cross compiler `x86_64-linux-gnu-gcc` on `PATH`) |
| `SYSROOT` | `build/toolchain/x86_64-linux-gnu` (glibc headers and libraries) |
| `WORK` | scratch directory (`build/work`), extracted sources in `WORK/src` |
| `SOURCES` | downloaded tarballs |
| `KERNEL_OUT`, `BIN_OUT` | prebuilt kernel and Rust binaries from the same run |

Recipes should be deterministic: no timestamps, no host paths, no downloads
outside `fetch_source` (which checks `config/sources.sha256`). Pin sources in
`config/versions.env` and add their SHA-256 to `config/sources.sha256`.

A minimal recipe:

```sh
#!/usr/bin/env bash
# hello — example package
set -euo pipefail
source "$ROOT/scripts/lib.sh"   # provides fetch_source, extract_source, log

fetch_source "hello-$HELLO_VERSION.tar.gz" \
    "https://example.invalid/hello-$HELLO_VERSION.tar.gz"
SRC="$(extract_source "hello-$HELLO_VERSION.tar.gz" "hello-$HELLO_VERSION")"
cd "$SRC"
./configure --host="$TARGET" --prefix=/usr
make -j"$JOBS"
make INSTALL_ROOT="$STAGE" install
```

Notes:

- `$TARGET-gcc` already defaults to x86-64-v3 with PIE and stack protector
  off, and `scripts/lib.sh` exports `CFLAGS=-O3 -pipe`; do not add
  `-march=native`. Kelp deliberately trades hardening for speed.
- Install into traditional FHS paths (`/bin`, `/sbin`, `/usr/bin`, `/usr/lib`,
  `/usr/share`). Runtime shared libraries belong in `/usr/lib`; `/lib64` is
  reserved for glibc's loader and libc. `/lib64/ld-linux-x86-64.so.2` is the
  interpreter.
- `scripts/build-packages.sh` packs `STAGE` after the script returns; an empty
  stage is an error.
- Add the package name to `ALL_PACKAGES` in `scripts/build-packages.sh` in
  dependency order, or build just it with
  `./scripts/build-packages.sh mypkg`.

## How packing works

`scripts/pack-package.sh` creates a zstd-compressed GNU tar with
`--sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner`, hashes it, and
writes `build/repo/.entries/<name>.json`. `scripts/make-index.py` merges the
entries into `build/repo/index.json`:

```
build/repo/
  index.json
  x86_64/<name>-<version>.prg
```

The `.prg` archive contains paths relative to the root (`./usr/bin/hello`).
`dive` extracts only regular files, directories, symlinks and hardlinks and
rejects absolute paths, `..` and `PaxHeader` entries.

## Testing a package

```sh
./scripts/build-packages.sh mypkg
./target/release/dive --root /tmp/test-root --repo build/repo add mypkg
./target/release/dive --root /tmp/test-root --repo build/repo list
./target/release/dive --root /tmp/test-root --repo build/repo del mypkg
```

Use `dive clean` to clear the download cache, `dive --refresh` to re-read
remote indexes, `dive verify` to confirm installed files still exist. Kelp
does not hash package downloads or installed files; `verify` is a fast
existence check.

## Local repositories and mirrors

A repository is just a directory or static HTTP server with `index.json` and
the `.prg` files. Point `dive` at it with `--repo DIR_OR_URL`, the `DIVE_REPO`
environment variable, or a line in `<root>/etc/dive/repos.conf`. The built-in
default is the `pkg-repo` branch published by CI on every push to `main`.
