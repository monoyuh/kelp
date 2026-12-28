# Switching from Alpine

Peregrine keeps what makes Alpine attractive — small base, binary packages,
BusyBox-style minimalism, fast boot — and changes the two things that cause
friction for desktop and gaming use: the C library and the systems layer.

| | Alpine | Peregrine |
| --- | --- | --- |
| libc | musl | glibc 2.44 (no musl, no compat layer) |
| Packages | `.apk` + `apk` (C) | `.prg` (zstd tar) + `dive` (Rust) |
| Repository | APKINDEX + `.apk` | `index.json` + one `.prg` per package |
| Init | OpenRC (shell scripts) | `peregrine-init` (Rust PID 1, TOML services) |
| Shell/userland | BusyBox | BusyBox (same applets) |
| CPU baseline | x86-64 (often v2) | x86-64-v3 (Haswell: AVX2/FMA/BMI2) |
| `/` layout | merged `/usr` with `/bin` etc. symlinks | traditional FHS (`/bin`, `/sbin`, `/lib64`, `/usr`) |
| Build model | CI/builder builds binaries | CI builds everything from pinned sources; users download |

## Why glibc

Most proprietary Linux software is built against glibc. On musl that includes
Wine/Proton games (osu!stable, many Steam titles), closed-source tools and
some language runtimes. The typical workaround is a second libc plus a
container or namespace launcher (bubblewrap, Flatpak sandboxes, `proot`,
distrobox). That adds latency and moving parts. Peregrine only ships glibc,
so ordinary glibc binaries run directly on the host.

The tradeoff is a slightly larger libc (~3 MB vs ~600 KB). That is noise next
to a desktop install, and the base system is still minimal: BusyBox, glibc,
`dive`, `peregrine-init`, a kernel and a few config files, with nothing else
running by default.

## Command map

| Alpine | Peregrine |
| --- | --- |
| `apk add foo` | `dive add foo` |
| `apk del foo` | `dive del foo` |
| `apk upgrade` | `dive upgrade` |
| `apk search query` | `dive search query` |
| `apk info -a foo` | `dive info foo` |
| `apk info` | `dive list` |
| `apk info -L foo` (installed) | `dive files foo` |
| `apk update` | `dive sync` |
| `apk cache clean` | `dive clean` |
| `/etc/apk/repositories` | `/etc/dive/repos.conf` (or `--repo` / `$DIVE_REPO`) |
| `apk add --root /mnt ...` | `dive --root /mnt add ...` |

`dive` has no transaction database server and no lock files: installed state
is one JSON manifest per package in `/var/lib/dive/installed/`, written
atomically (`.part` + rename). A transaction downloads and SHA-256-verifies
every archive before unpacking any file.

## Services

Alpine uses OpenRC init scripts under `/etc/init.d`. Peregrine's PID 1 reads
`/etc/peregrine/services.toml`:

```toml
[[service]]
name = "ttyS0"
exec = ["/sbin/getty", "-n", "-l", "/bin/sh", "115200", "ttyS0", "vt100"]
```

There is also a one-shot `/etc/peregrine/rc` hook that runs before services
start (used for loopback and the console welcome). Services are respawned on
exit with backoff; `respawn = false` makes a service one-shot. `SIGTERM`,
`SIGINT` and Ctrl-Alt-Del stop services and power off.

## What is not here yet

Peregrine 0.3.0 is a live base system: serial/console shell, `dive`, kernel,
live ISO, binary repository and an experimental `peregrine-install` disk
installer. There is no network daemon or user/password setup yet, no package
set beyond the base, and no desktop stack or Wine. See
[../ROADMAP.md](../ROADMAP.md); packages are added as recipes and built in CI
like the base ones.

## Differences in filesystem layout

`/bin`, `/sbin` and `/lib64` are real directories, not symlinks to `/usr`:

- glibc's loader and versioned libraries live in `/lib64`
- application libraries and development files live in `/usr/lib`
- headers live in `/usr/include`

Both `/lib64` and `/usr/lib` are compiled into the dynamic loader's search
path, so libraries installed either way are found.
