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

Recipes should be deterministic: no timestamps, no host paths, and no source
downloads outside `fetch_source` or a detached Git checkout verified against
a full commit pin. Pin source versions/commits in `config/versions.env`; add
archive SHA-256 values to `config/sources.sha256`.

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
- `scripts/build-packages.sh` packs a runtime-only copy of `STAGE` after the
  script returns (see "How packing works"); an empty build stage is an error.
  Header-only packages left with no runtime files fall back to packing the
  full stage.
- `STAGE` may contain headers, static libraries, pkg-config files and other
  build-time development files: later recipes see them through
  `stage_deps_prefix`, but they are filtered out of the `.prg`.
- Add the package name to `ALL_PACKAGES` in `scripts/build-packages.sh` in
  dependency order, or build just it with
  `./scripts/build-packages.sh mypkg`.

## How packing works

`scripts/pack-package.sh` creates a zstd-compressed GNU tar with
`--sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner`, hashes it, and
writes `build/repo/.entries/<name>.json`. `scripts/make-index.py` merges the
entries into `build/repo/index.json`:

Before packing, `scripts/build-packages.sh` runs `prepare_runtime_stage` to
copy `build/work/stage/<pkg>` to `build/work/pack/<pkg>` and delete build-time
development files from the copy only (the original stage stays intact for
later recipes):

- `/usr/include` and other header trees (`/usr/share/gir-1.0`,
  `/usr/share/vala`, `/usr/lib/glib-2.0/include`);
- static libraries (`*.a`), libtool archives (`*.la`), startup objects
  (`crt*.o`) and any other `*.o` under `/usr/lib`;
- pkg-config files (`/usr/lib/pkgconfig`, `/usr/share/pkgconfig`), CMake and
  aclocal macros (`/usr/share/cmake`, `/usr/share/aclocal`).

Kelp has no compiler on target, so `.prg` packages ship runtime files only;
licenses, docs, locales, terminfo, fonts and other runtime data are kept.
glibc also drops its debug/symbol tables and the unused CJK/legacy `gconv`
conversion tables at build time, and IceWM ships only its fallback `default`
theme (KelpAurora comes from `kelp-desktop`).
`installed_size` in the index entry is computed from the filtered tree. If
filtering leaves no runtime files at all (the header-only build dependencies
`xorgproto`, `xtrans` and `vulkan-headers`), the package is packed from the full unfiltered build
stage with a log message instead, so `scripts/stage-repo.sh` consumers such as
the Firefox workflow can still stage it from the published repository.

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

Repository layout:

```
repo/
  index.json                  # format 1: arch, generated timestamp, packages[]
  x86_64/<name>-<version>.prg # zstd-compressed tar archives
```

`.entries/` is only used while building `index.json`; it is not needed by
clients and CI removes it before publishing the `pkg-repo` branch. For a
single package, build it and copy `build/repo/index.json` and its `.prg`
file to the server. When serving several locally built packages, keep all
entries under `build/repo/.entries/` and run
`python3 scripts/make-index.py build/repo` once more after building them.

### Pointing `dive` at a mirror

`dive` reads repositories in this order (first is used first; duplicate
package names are resolved in favor of earlier entries):

1. every `--repo DIR_OR_URL` option, if given (replaces the config);
2. `$DIVE_REPO` (space-separated list), if set;
3. lines in `<root>/etc/dive/repos.conf` (`#` starts a comment);
4. the built-in default `https://raw.githubusercontent.com/monoyuh/kelp/pkg-repo`.

Example `/etc/dive/repos.conf` for a LAN mirror with the upstream as
fallback:

```sh
https://mirror.lan/kelp
https://raw.githubusercontent.com/monoyuh/kelp/pkg-repo
```

`--root /mnt ...` uses `/mnt/etc/dive/repos.conf` when present. A remote
index is cached under `<root>/var/cache/dive/`; run `dive sync` (or pass
`--refresh`) to fetch it again after the mirror changes. Remote index and
package fetches retry transient network/HTTP failures up to five times with
exponential backoff, and cached/partial downloads are checked against the
index's `package_size` so a truncated transfer is fetched again instead of
being kept. Downloaded archives are cached under `/var/cache/dive/pkgs/`
keyed by the index's `sha256` field; `dive clean` empties the cache. The index hash is only a cache key: `dive`
does not verify package hashes or signatures on install (speed over
integrity), so a mirror is trusted exactly as much as the transport/operator
serving it.

### Mirroring the official `pkg-repo`

On every successful `main` build, the freshly built `index.json` plus
`x86_64/*.prg` are merged into the `pkg-repo` branch: new entries overwrite
same-name packages, while separately built packages such as Firefox are
preserved. To run a read-only mirror, check out that branch periodically and
serve the directory with any static file server:

```sh
git clone --depth 1 --branch pkg-repo https://github.com/monoyuh/kelp.git kelp-mirror
# refresh later:
git -C kelp-mirror fetch --depth 1 origin pkg-repo && \
    git -C kelp-mirror reset --hard FETCH_HEAD
# serve kelp-mirror/ with nginx, Caddy, lighttpd, or python3 -m http.server
```

For an internal APT-style cache or snapshot, copy `index.json` and the
`.prg` files from a checkout (or from the CI `packages` artifact's
`build/repo/`) to your server and point clients at its base URL. Keep
`x86_64/` intact when replacing `index.json` so clients do not fetch a
package that the new index references before the archive is in place.
