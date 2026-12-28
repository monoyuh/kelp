# Peregrine Linux

A small, fast, source-built Linux distribution for low-end and Haswell-class
x86-64 machines. **glibc, not musl. Rust at the core. Binary packages for
everything.** No bubblewrap, no emulation layer for running ordinary Linux
binaries, and no Chromium-OS-style container dance.

Peregrine is a from-scratch rebuild — it is not Arch, not Alpine and not a
respin of anything. Every binary in the base system is compiled by our CI from
pinned upstream sources with a toolchain we build ourselves:
binutils → Linux headers → GCC (stage 1) → glibc → GCC (stage 2, C/C++).

```
NAME="Peregrine Linux"
ID=peregrine
x86-64-v3 baseline (Haswell: AVX2, FMA, BMI2)
```

## Why it exists

Alpine is tiny and fast, but musl breaks a class of software people actually
run — notably Wine/Proton games (osu!stable, Steam titles) — and the usual
answer is "install a compatibility layer or a second libc". Peregrine keeps
the small footprint and the binary-package model, but uses **glibc only**, so
Linux binaries and games that expect glibc just work.

- **Fast binary package manager.** `dive`, written in Rust, installs zstd
  `.prg` archives fetched from a plain static repository (`index.json` + one
  file per package), verifies SHA-256 before touching the root, and unpacks
  in-process — no `tar`/`gzip` subprocesses, no database daemon, no lock files.
- **Rust-powered systems layer.** `dive` (package manager) and
  `peregrine-init` (PID 1, service supervisor) are memory-safe Rust. The rest
  of the base userland is BusyBox.
- **Low storage, low RAM.** The base install is glibc, a GCC runtime, BusyBox,
  `dive`, `peregrine-init`, a kernel and a few config files. The live image
  boots to a shell in 512 MB of RAM (QEMU smoke test) with room to spare.
- **Haswell floor, built in the compiler.** GCC is configured with
  `--with-arch=x86-64-v3` and Rust with `-C target-cpu=x86-64-v3`, so
  AVX2/FMA/BMI2 are used throughout without per-package flags.
- **Built in CI, never on your machine.** GitHub Actions compiles the
  toolchain, every package and the live ISO, then publishes the binary
  repository to the `pkg-repo` branch. Users only download binaries.

## Try the live image

Release `v0.3.0` publishes `peregrine-0.3.0-x86_64.iso` on the
[GitHub releases page](https://github.com/monoyuh/peregrine/releases/tag/v0.3.0),
and every `Build` workflow run uploads the current ISO as the
`peregrine-live-iso` artifact. Boot it in QEMU:

```sh
qemu-system-x86_64 -m 512M -smp 2 -cpu max \
    -cdrom peregrine-0.3.0-x86_64.iso \
    -display none -serial stdio -no-reboot -nic user,model=e1000
```

Or on real hardware (BIOS or UEFI) by writing the ISO to a USB stick
(`dd if=peregrine-0.3.0-x86_64.iso of=/dev/sdX bs=4M`).

The live system boots straight to a passwordless root shell on tty1 and on the
serial port, supervised by `peregrine-init`. You can browse the system with
BusyBox, inspect the package database with `dive list`, and power off with
`poweroff -f`. The live initramfs includes `/boot/vmlinuz-linux` so the
installer can put the kernel on the target disk. Common wired NIC drivers
(e1000/e1000e/igb/igc/r8169/virtio-net and USB Ethernet) are built in; the
`network` service runs `udhcpc` automatically on wired Ethernet interfaces and
writes `/etc/resolv.conf` from the lease. You can still configure an interface
manually with `udhcpc -i eth0` (or `enp…`). Wireless needs firmware and a
supplicant: the `wpa_supplicant` package (with `libnl` and `openssl`) is in the
package repository, but Wi-Fi firmware and automatic wireless setup are not in
the base image yet. At boot `/etc/peregrine/rc`
also enables zram swap (zstd, 50% of RAM capped at 4 GiB; tune or disable it
in `/etc/peregrine/zram.conf`).

To install Peregrine onto a disk from the live system (wipes the whole disk):

```sh
peregrine-install /dev/sdX          # asks you to type 'yes'
peregrine-install --yes /dev/nvme0n1 --hostname peregrine \
    --root-password 'secret' --user alice --user-password 'secret'
peregrine-install --config install.conf /dev/sda
```

It creates a GPT with an EFI System Partition (`/boot`, FAT32), a 1 MiB BIOS
boot partition and an ext2 root, copies the live root filesystem, writes
`/etc/fstab` and `/etc/hostname`, and installs Limine for both UEFI and legacy
BIOS boot. The installed kernel mounts the root partition directly by
`PARTUUID` (no initramfs: AHCI, NVMe, USB storage and ext4 are built in).

`--root-password` stores a SHA-512 crypt hash in `/etc/shadow` (mode 0600) and
switches the installed console getty from the live passwordless shell to a
real `/bin/login` prompt; `--user NAME` additionally creates UID/GID 1000,
`/home/NAME`, and a copy of `/etc/skel`. Pass `-` to read a password from
stdin instead of the argument list. `--config FILE` reads a simple `key=value`
file (`disk`, `hostname`, `efi_size`, `root_password`, `user`, `user_password`,
`yes`); command-line flags override it. Without `--root-password` the installed
console remains a passwordless root shell, same as the live ISO.

> **Status: v0.3.0, early.** The base system, package manager, init, kernel,
> live ISO and binary repository work and are tested in CI. `peregrine-install`
> is experimental (no encryption yet), and there is no desktop environment or
> network manager — wired DHCP and zram work out of the box, while wireless
> and the desktop (planned: X11 + **IceWM**, no KDE) are next. See
> [ROADMAP.md](ROADMAP.md) for the plan (installer → packages → X11/IceWM
> desktop → Wine/Steam compatibility).

## Packages and repositories

A package is a `.prg` file: a zstd-compressed tar archive of files relative to
`/`, produced reproducibly (sorted entries, fixed mtime, root ownership).

Repositories are static:

```
index.json                 format 1, one entry per package with depends/sizes/sha256
x86_64/<name>-<ver>.prg    the archives
```

The default repository is the `pkg-repo` branch of this repository, served
through `raw.githubusercontent.com`. Point `dive` at a local directory, a
`file://` URL or any HTTP(S) mirror with `--repo`, `$DIVE_REPO`, or
`/etc/dive/repos.conf`.

```sh
dive sync                       # refresh cached indexes
dive search                     # list available packages
dive info hello                 # details for one package
dive add hello                  # install (dependencies resolved first)
dive upgrade                    # upgrade everything installed (never downgrades)
dive del hello                  # remove (refuses to break dependencies)
dive list                       # installed packages
dive files hello                # files owned by a package
dive verify                     # check installed files against recorded SHA-256
dive history                    # transaction log of installs, upgrades, removals
dive --root /mnt add peregrine-base kernel   # install into another root
```

Dependencies in package metadata may carry version constraints:
`libfoo>=2.0`, `bar=1.2-1`, `baz<3`. Versions are ordered with a dpkg-style
algorithm (`1.10 > 1.9`, `1.0~rc1 < 1.0`, optional `epoch:`), so `dive upgrade`
and versioned dependencies always pick the newer release. `dive add` will
upgrade an already-installed dependency if a new package requires a newer
version than the one on disk.

`dive` verifies every archive against the SHA-256 in the index and fetches
all archives of a transaction before unpacking any, so a bad download or
corrupted mirror cannot leave a half-installed system. It also scans the
archive file lists first and refuses a transaction that would overwrite a
path owned by another package (`--force` overrides). Each installed package
has a JSON manifest in `/var/lib/dive/installed/` listing its files and the
SHA-256 of each regular file, so `dive verify` can detect missing or modified
files later. Every install, upgrade and removal is appended to
`/var/lib/dive/history.jsonl` and shown by `dive history [N]`.

## Base packages

| Package         | Contents                                                         |
| --------------- | ---------------------------------------------------------------- |
| `glibc`         | glibc 2.44 runtime, loader, headers, startup files               |
| `gcc-runtime`   | `libstdc++.so.6`, `libgcc_s.so.1`                                |
| `busybox`       | `ash`, coreutils, `getty`, `ip`, `vi`, … (one binary, relative symlinks) |
| `dive`          | the Rust package manager                                         |
| `peregrine-init`| Rust PID 1 and service supervisor (`/sbin/init`)                 |
| `kernel`        | Linux 6.18 LTS bzImage and stripped modules                      |
| `peregrine-base`| `/etc` overlay, `os-release`, `rc`, `services.toml`, `/init`     |
| `nano`          | GNU nano editor (default `$EDITOR`; no vim), with ncurses/terminfo  |

Layout is traditional FHS, not merged-`/usr`: real `/bin`, `/sbin`, `/lib64`,
`/usr/lib`. On x86-64 glibc puts the runtime shared objects and
`ld-linux-x86-64.so.2` in `/lib64` and development files (`crt*.o`, `libc.so`
scripts, headers) in `/usr/lib` and `/usr/include`.

### Init and services

`peregrine-init` is PID 1. It mounts `/dev` (devtmpfs), `/dev/pts`, `/proc`,
`/sys`, `/run`, `/tmp`, `/dev/shm` and cgroup2, sets the hostname from
`/etc/hostname`, runs the one-shot `/etc/peregrine/rc`, then supervises the
services in `/etc/peregrine/services.toml`:

```toml
[[service]]
name = "tty1"
exec = ["/sbin/getty", "-n", "-l", "/bin/sh", "38400", "tty1", "linux"]
```

Services are respawned on exit with exponential backoff for crash loops.
`SIGTERM`/`SIGINT` (including Ctrl-Alt-Del) stop services, sync and power
off. If the config is missing or invalid, PID 1 falls back to an emergency
root shell on tty1. `peregrine-init --check-config [PATH]` validates a file
without booting.

### Kernel

Linux 6.18 LTS, configured by `config/kernel/gen-config.sh` from the
upstream x86-64 defconfig: `PREEMPT_DYNAMIC` (the live ISO boots with
`preempt=full`), `HZ=1000`, `CONFIG_NTSYNC` (NT synchronization primitives
for Wine/Proton), zram with zstd, overlayfs, cgroup v2, namespaces, seccomp,
EFI/VESA framing and DRM fbdev console (so UEFI machines without VGA text
mode still get a console), virtio, and common network/audio drivers as
modules, no debug info, tracing or module signature payload. Hardware GPU
drivers (i915/amdgpu/nouveau/virtio-gpu) are left out until a Mesa/Wayland
userspace is packaged; the console uses simpledrm/EFI and VESA. USB HID,
xHCI/EHCI, PS/2 keyboard, AHCI and NVMe are built in because the live
initramfs has no udev or module loader and must be usable on real hardware.
Userspace is compiled for x86-64-v3; the kernel itself is built for generic
x86-64 so early boot and EFI stubs never see AVX instructions.

## Build it yourself

Nothing is compiled on your machine unless you ask for it. For development,
either use the devcontainer (`.devcontainer/devcontainer.json`, works with
Codespaces) or a Debian/Ubuntu machine with the usual C build tools plus Rust,
`xorriso`, `cpio`, `zstd` and `qemu-system-x86`.

```sh
./toolchain/build.sh        # binutils, headers, GCC 1, glibc, GCC 2 -> build/toolchain
./scripts/build-packages.sh # Rust tools, kernel, all recipes -> build/repo
./scripts/build-iso.sh      # install rootfs with dive, build Limine ISO
./scripts/smoke-test.py peregrine-0.3.0-x86_64.iso build/smoke.log
cargo test --workspace --locked
```

All outputs live under `build/`; sources are pinned in `config/versions.env`
and verified against `config/sources.sha256`.

### CI pipeline (`.github/workflows/build.yml`)

1. **test** — shell/Python syntax checks and `cargo test` for `dive` (34
   unit tests + 13 end-to-end CLI tests against a synthetic repository),
   `peregrine-init` (6 tests) and `peregrine-install` (13 tests including
   GPT, config parsing, account shadow updates and login service config).
2. **toolchain** — restores the cached glibc toolchain, or builds it from
   source if the cache key changed (`toolchain.yml` keeps it warm on `main`).
3. **packages** — builds Rust binaries, the kernel and every recipe, then
   uploads `build/repo`, `dive` and the kernel image.
4. **iso** — installs the base system from the fresh repository with `dive`,
   builds the initramfs and Limine ISO, boots it in QEMU with 512 MB RAM on
   both BIOS and UEFI, checks os-release, kernel release, `dive list`, zram
   swap and automatic DHCP on an emulated e1000 NIC, then runs
   `scripts/install-test.py`: installs to a sparse disk, reboots the installed
   system, logs in over serial as root, and checks fstab, `/boot` contents,
   accounts, zram and `dive`.
5. On pushes to `main`, the binary repository is force-synced to the
   `pkg-repo` branch.

## Repository layout

```
toolchain/        LFS-style glibc cross-toolchain build script
config/           pinned versions, source checksums, kernel config generator
packages/         one directory per package: meta.env + build.sh
base/overlay/     files shipped by peregrine-base (/etc, /root)
dive/             Rust package manager
init/             Rust PID 1 + service supervisor
scripts/          kernel/package/ISO builds, repo index, QEMU smoke test
.github/          CI workflows (build + toolchain cache warmer)
docs/             architecture notes
ROADMAP.md        what comes after the base system
```

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
