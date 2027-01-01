<div align="center">

  <h1>Kelp Linux</h1>

  <p><strong>Small. Fast. Source-built.</strong><br>
  A glibc-only Linux distribution for low-end and Haswell-class x86-64 machines.<br>
  Rust at the core, binary packages built in CI, zero local compiling.</p>

  <p>
    <a href="https://github.com/monoyuh/kelp/actions/workflows/build.yml"><img src="https://github.com/monoyuh/kelp/actions/workflows/build.yml/badge.svg?branch=main&style=flat-square" alt="Build status"></a>
    <a href="https://github.com/monoyuh/kelp/releases"><img src="https://img.shields.io/github/v/release/monoyuh/kelp?style=flat-square&label=release&color=1f9d6b&labelColor=0b201a" alt="Latest release"></a>
    <a href="LICENSE"><img src="https://img.shields.io/github/license/monoyuh/kelp?style=flat-square&color=1f9d6b&labelColor=0b201a" alt="License"></a>
    <img src="https://img.shields.io/badge/libc-glibc%202.44-1f9d6b?style=flat-square&labelColor=0b201a" alt="glibc 2.44">
    <img src="https://img.shields.io/badge/arch-x86--64--v3%20(Haswell)-1f9d6b?style=flat-square&labelColor=0b201a" alt="x86-64-v3">
    <img src="https://img.shields.io/badge/rust-powered-1f9d6b?style=flat-square&labelColor=0b201a&logo=rust&logoColor=white" alt="Rust powered">
    <img src="https://img.shields.io/github/last-commit/monoyuh/kelp?style=flat-square&label=last%20commit&color=1f9d6b&labelColor=0b201a" alt="Last commit">
  </p>

  <p>
    <a href="#quick-start">Quick start</a> ·
    <a href="#packages">Packages</a> ·
    <a href="#under-the-hood">Under the hood</a> ·
    <a href="#build-it-yourself">Build it</a> ·
    <a href="ROADMAP.md">Roadmap</a>
  </p>
</div>

---

## Why Kelp?

Kelp is a from-scratch rebuild — not Arch, not Alpine and not a respin of anything. Every binary in the base system is compiled by CI from pinned upstream sources with a toolchain we build ourselves: binutils → Linux headers → GCC (stage 1) → glibc → GCC (stage 2, C/C++).

| | |
|---|---|
| **glibc, never musl** | Alpine is tiny and fast, but musl breaks a class of software people actually run — notably Wine/Proton games (osu!stable, Steam titles). Kelp keeps the small footprint without the second-libc workaround: ordinary glibc binaries run directly on the host. |
| **Binary packages built in CI** | `dive` installs zstd `.prg` archives from a static repository, resolves dependencies, and unpacks in-process — no `tar`/`gzip` subprocesses, no daemon, no lock files, and no checksum hashing on install. Users never compile. |
| **Rust systems layer** | `dive` (package manager), `kelp-init` (PID 1 / service supervisor) and `kelp-install` (disk installer) are memory-safe Rust. The rest of the base userland is BusyBox. |
| **Tiny by default** | glibc, a GCC runtime, BusyBox, the kernel, config glue, `nano` + `ncurses`, and nothing extra. The live image boots to a shell in 512 MB of RAM with room to spare. |
| **Haswell floor, built in** | GCC is configured with `--with-arch=x86-64-v3` and Rust with `-C target-cpu=x86-64-v3`, so AVX2/FMA/BMI2 are available throughout without per-package flags. |
| **Speed over hardening** | Performance is the first priority: PIE and stack protector are off by default for C/C++/glibc builds, userland is built at `-O3`, the kernel is built at `-O3` with the **BORE** scheduler, CPU mitigations, KASLR, audit and hardening checks disabled, and `dive` skips archive/file SHA-256 verification. `mitigations=off nokaslr nowatchdog` are on every boot entry. |
| **Your own boot chain** | Our own glibc cross-toolchain, Linux 6.18 LTS kernel, hybrid BIOS/UEFI Limine ISO, direct `root=PARTUUID` boot without an initramfs on installed systems. |

> [!NOTE]
> **Status: v0.3.0, early.** The base system, package manager, init, kernel, live ISO and binary repository work and are tested in CI. `kelp-install` is experimental (no disk encryption — intentionally traded for speed). There is no desktop environment or network manager yet — wired DHCP, zram swap, `nano`, and the optional `wpa_supplicant` package work, while the X11 + **IceWM** desktop with **underterm** as the default terminal (no KDE, no Wayland requirement) is next. See [ROADMAP.md](ROADMAP.md). Kelp is deliberately **speed-first**: build-time hardening, exploit mitigations and install-time hash checks are traded away for speed and minimal overhead.

<div align="center">

## Quick start

Release [`v0.3.0`](https://github.com/monoyuh/kelp/releases/tag/v0.3.0) ships `kelp-0.3.0-x86_64.iso`, and every `Build` workflow run uploads the current ISO as the `kelp-live-iso` artifact.

```sh
qemu-system-x86_64 -m 512M -smp 2 -cpu max \
    -cdrom kelp-0.3.0-x86_64.iso \
    -display none -serial stdio -no-reboot -nic user,model=e1000
```

Or write it to a USB stick for real hardware (BIOS or UEFI):

```sh
dd if=kelp-0.3.0-x86_64.iso of=/dev/sdX bs=4M status=progress
```

The live system boots straight to a passwordless root shell on tty1 and the serial port, supervised by `kelp-init`. Edit files with `nano` (the default `$EDITOR`/`$VISUAL`), browse with BusyBox, inspect packages with `dive list`, and power off with `poweroff -f`. Common wired NIC drivers (e1000/e1000e/igb/igc/r8169/virtio-net and USB Ethernet) are built in; the `network` service runs `udhcpc` automatically on wired Ethernet interfaces and writes `/etc/resolv.conf` from the lease. At boot `/etc/kelp/rc` also enables zram swap (zstd, 50% of RAM capped at 4 GiB; tune or disable in `/etc/kelp/zram.conf`).

Wireless needs firmware and a supplicant: the `wpa_supplicant` package (with `libnl` and `openssl`) is in the binary repository, but Wi-Fi firmware and automatic wireless setup are not in the base image yet.

### Install to disk

> [!WARNING]
> Installing wipes the whole target disk. Double-check the device name.

```sh
kelp-install /dev/sdX          # asks you to type 'yes'
kelp-install --yes --hostname kelp --root-password 'secret' \
    --user alice --user-password 'secret' /dev/nvme0n1
kelp-install --config install.conf /dev/sda
```

`kelp-install` creates a GPT with an EFI System Partition (`/boot`, FAT32), a 1 MiB BIOS boot partition and an ext2 root, copies the live root filesystem, writes `/etc/fstab` and `/etc/hostname`, and installs Limine for both UEFI and legacy BIOS boot. The installed kernel mounts the root partition directly by `PARTUUID` (no initramfs: AHCI, NVMe, USB storage and ext4 are built in).

`--root-password` stores a SHA-512 crypt hash in `/etc/shadow` (mode 0600) and switches the installed console getty from the live passwordless shell to a real `/bin/login` prompt. `--user NAME` additionally creates UID/GID 1000, `/home/NAME`, and a copy of `/etc/skel`. Use `-` to read a password from stdin instead of the argument list. `--config FILE` reads a simple `key=value` file (`disk`, `hostname`, `efi_size`, `root_password`, `user`, `user_password`, `yes`); command-line flags override it. Without `--root-password` the installed console remains a passwordless root shell, same as the live ISO.

The live image, and therefore an installed copy, includes the X11/IceWM desktop (`kelp-desktop`). Launch it from the console with `kelp-startx`, **not** bare `startx`: Xorg is built without udev, and only `kelp-startx` generates the per-session evdev keyboard/pointer configuration from sysfs and sets up the modesetting/fbdev device config. Running bare `startx` starts Xorg without that input configuration, so the mouse and keyboard may not work. On a minimal install without the desktop packages, install it first with `dive add kelp-desktop`.

## Packages

A `.prg` package is a zstd-compressed tar archive of files relative to `/`, produced reproducibly (sorted entries, fixed mtime, root ownership). Repositories are static: `index.json` (format 1) plus one archive per package under `x86_64/`.

### Base packages

| Package | What it gives you |
|---|---|
| `glibc` | glibc 2.44 runtime, loader, headers, startup files |
| `gcc-runtime` | `libstdc++.so.6`, `libgcc_s.so.1` |
| `busybox` | `ash`, coreutils, `getty`, `ip`, `vi`, … (one binary, relative symlinks) |
| `dive` | the Rust package manager |
| `kelp-init` | Rust PID 1 and service supervisor (`/sbin/init`) |
| `kelp-install` | Rust disk installer (`/usr/bin/kelp-install`) |
| `limine` | Limine BIOS/UEFI boot files and host tool |
| `kernel` | Linux 6.18 LTS bzImage and stripped modules |
| `kelp-base` | `/etc` overlay, `os-release`, `rc`, `services.toml`, `/init` |
| `nano` | GNU nano editor (default editor; no vim), syntax highlighting |
| `ncurses` | `libncursesw` runtime, headers and common terminfo entries |

### Optional packages

Published in the repository, kept out of the base image so wired/offline installs stay small:

| Package | What it gives you |
|---|---|
| `wpa_supplicant` | WPA/WPA2/WPA3 (SAE) supplicant, `wpa_cli`, `wpa_passphrase`, and `/etc/wpa_supplicant/wpa_supplicant.conf.example` (pulls in `libnl` and `openssl`) |
| `libnl` | netlink libraries used by the nl80211 driver |
| `openssl` | `libssl`/`libcrypto` shared libraries and the `openssl` CLI |
| `ca-certificates` | Mozilla root CA bundle (`/etc/ssl/certs/ca-certificates.crt`, `/etc/ssl/cert.pem`) |
| `flatpak` | opt-in Flatpak CLI/library and sandbox helpers (`bubblewrap`, `xdg-dbus-proxy`, `fuse3`, libostree/AppStream); not in the live ISO or default session. See [docs/flatpak.md](docs/flatpak.md) |
| `dmenu` | opt-in X11 dynamic menu, `dmenu_path`/`dmenu_run`, `stest` and man pages; not in the live ISO or default session. See [docs/launchers.md](docs/launchers.md) |
| `rofi` | opt-in X11 application launcher/window switcher with `underterm` terminal support (`rofi-sensible-terminal`); pulls the XCB/XKB launcher libraries and `cairo>=1.18.6-1`. Not in the live ISO or default session. See [docs/launchers.md](docs/launchers.md) |

Install optional packages with `dive add wpa_supplicant`. No `vim`, `zlib`, `e2fsprogs`, `dosfstools`, `htop`, `tmux`, `less`, `python3`, `make`, `pkg-config`, `pciutils`, `usbutils`, `parted`, `iproute2`, `iwd`, `dhcpcd`, `openssh` or `git` by default: BusyBox already covers `vi`, `less`, `ip`, `mkfs.vfat`/`mke2fs`, `fdisk` and `wget`.

### Using `dive`

The default repository is the `pkg-repo` branch at `https://raw.githubusercontent.com/monoyuh/kelp/pkg-repo`. Point `dive` at a local directory, a `file://` URL or any HTTP(S) mirror with `--repo`, `$DIVE_REPO`, or `/etc/dive/repos.conf`.

```sh
dive sync                       # refresh cached indexes
dive search                     # list available packages
dive info nano                  # details for one package
dive add wpa_supplicant         # install (dependencies resolved first)
dive upgrade                    # upgrade everything installed (never downgrades)
dive del hello                  # remove (refuses to break dependencies)
dive list                       # installed packages
dive files nano                 # files owned by a package
dive verify                     # check installed files still exist (no hashing)
dive history                    # transaction log of installs, upgrades, removals
dive --root /mnt add kelp-base kernel   # install into another root
```

Dependencies in package metadata may carry version constraints (`libfoo>=2.0`, `bar=1.2-1`, `baz<3`). Versions use a dpkg-style comparison (`1.10 > 1.9`, `1.0~rc1 < 1.0`, optional `epoch:`), so `dive upgrade` and versioned dependencies always pick the newer release. `dive add` upgrades an already-installed dependency if needed.

`dive add`, `upgrade` and `del` are transactional: before touching the root they journal the transaction and back up affected files, manifests and the history offset. An error rolls the whole transaction back, and if the machine loses power mid-install the next `dive` command restores the previous state automatically.

`dive` fetches all archives of a transaction before unpacking any, skips checksum hashing on downloads and installs (the index SHA-256 is only a cache filename), and scans archive file lists first so it can refuse to overwrite a path owned by another package (`--force` overrides). `dive verify` only checks that files listed in the manifest still exist. Each installed package has a JSON manifest in `/var/lib/dive/installed/`; each transaction is appended to `/var/lib/dive/history.jsonl`.

## Under the hood

```mermaid
%%{init: {'theme': 'base', 'themeVariables': {'primaryColor': '#0d3329', 'primaryTextColor': '#e7f7f0', 'primaryBorderColor': '#2fbf71', 'lineColor': '#4fb58c', 'secondaryColor': '#08211b', 'tertiaryColor': '#05100d', 'fontFamily': 'monospace'}}}%%
flowchart LR
    A["Pinned upstream sources<br/>config/sources.sha256"] --> B["Cross-toolchain<br/>binutils · GCC 16 · glibc 2.44"]
    B --> C["GitHub Actions CI"]
    C --> D["Binary .prg repository<br/>pkg-repo branch"]
    D --> E["dive<br/>resolve · fetch · install"]
    E --> F["Live ISO<br/>Limine BIOS + UEFI"]
    E --> G["Installed disk<br/>GPT · Limine · ext2"]
```

### Init and services

`kelp-init` is PID 1. It mounts `/dev` (devtmpfs), `/dev/pts`, `/proc`, `/sys`, `/run`, `/tmp`, `/dev/shm` and cgroup2, sets the hostname from `/etc/hostname`, runs the one-shot `/etc/kelp/rc`, then supervises the services in `/etc/kelp/services.toml`:

```toml
[[service]]
name = "tty1"
exec = ["/sbin/getty", "-n", "-l", "/bin/sh", "38400", "tty1", "linux"]
```

Services are respawned on exit with exponential backoff for crash loops. `SIGUSR1` (`halt`) halts, `SIGUSR2`/`SIGINT` (`poweroff`, Ctrl-Alt-Del) power off, and `SIGTERM` (`reboot`) reboots; each stops service process groups, syncs and remounts `/` read-only first. If the config is missing or invalid, PID 1 falls back to an emergency root shell on tty1. `kelp-init --check-config [PATH]` validates a file without booting.

### Kernel

Linux 6.18 LTS, generated by `config/kernel/gen-config.sh` from the upstream x86-64 defconfig with two patches in `config/kernel/patches/` (the CachyOS **BORE 7.0.4** burst-oriented scheduler, and the `CC_OPTIMIZE_FOR_PERFORMANCE_O3` kernel option that upstream lacks). Built at `-O3` with full preemption (`PREEMPT_DYNAMIC`, live ISO boots with `preempt=full`), `HZ=1000`, and no stack protector, KASLR, CPU mitigations, audit or security/LSM stack (boot entries pass `mitigations=off nokaslr nowatchdog`). Memory and I/O follow CachyOS defaults: transparent hugepages always, multigenerational LRU, CPU-partial SLUB, io_uring, FUSE passthrough/io_uring, plus runtime VM/scheduler tuning in `/etc/kelp/rc`. Also includes `CONFIG_NTSYNC` (NT synchronization primitives for Wine/Proton), zram with the zstd backend compiled in, BBR + fq built in and selected as the network defaults, overlayfs, cgroup v2, namespaces, seccomp, EFI/VESA framing and DRM fbdev console, virtio, the small QEMU bochs/virtio DRM drivers built in for VM modesetting, and common network/audio drivers as modules; no debug info, tracing or module signature payload. AMD GPUs are supported through `amdgpu` (built as a module and loaded by `/etc/kelp/rc` once the root filesystem and Polaris firmware are available) with Mesa/radeonsi and software fallback. i915 and nouveau remain disabled. USB HID, xHCI/EHCI, PS/2 keyboard, AHCI and NVMe are built in because the live initramfs has no udev or module loader. Userspace targets x86-64-v3; the kernel itself is generic x86-64 so early boot and EFI stubs never see AVX. Without udev, the supervised `/etc/kelp/dev-perms.sh` service keeps DRM, VT, evdev and ALSA nodes accessible to the desktop user, including GPUs or input devices that appear after boot.

### Layout

Traditional FHS, not merged-`/usr`: real `/bin`, `/sbin`, `/lib64`, `/usr/lib`. On x86-64 glibc puts the runtime shared objects and `ld-linux-x86-64.so.2` in `/lib64` and development files (`crt*.o`, `libc.so` scripts, headers) in `/usr/lib` and `/usr/include`.

## Build it yourself

Nothing is compiled on your machine unless you ask for it. For development, use the devcontainer (`.devcontainer/devcontainer.json`, works with Codespaces) or a Debian/Ubuntu machine with the usual C build tools plus Rust, `xorriso`, `cpio`, `zstd` and `qemu-system-x86`.

```sh
./toolchain/build.sh        # binutils, headers, GCC 1, glibc, GCC 2 -> build/toolchain
./scripts/build-packages.sh # Rust tools, kernel, all recipes -> build/repo
./scripts/build-iso.sh      # install rootfs with dive, build Limine ISO
./scripts/smoke-test.py kelp-0.3.0-x86_64.iso build/smoke.log
cargo test --workspace --locked
```

All outputs live under `build/`. Sources are pinned in `config/versions.env` and verified against `config/sources.sha256`.

### CI pipeline

[`.github/workflows/build.yml`](.github/workflows/build.yml) runs:

1. **test** — shell/Python syntax checks and `cargo test` for `dive` (38 unit + 16 end-to-end CLI tests against a synthetic repository, including crash-recovery rollback), `kelp-init` (6 tests) and `kelp-install` (13 tests: GPT, config parsing, account shadow updates and login service config).
2. **toolchain** — restores the cached glibc toolchain, or builds it from source if the cache key changed; `toolchain.yml` keeps it warm on `main`.
3. **packages** — builds Rust binaries, the kernel and every recipe (with a `ccache` cache for C/C++ objects), then uploads `build/repo`, `dive` and the kernel image.
4. **iso** — installs the base system from the fresh repository with `dive`, builds the initramfs and Limine ISO, boots it in QEMU with 512 MB RAM on both BIOS and UEFI, checks `os-release`, kernel release, `dive list`, zram swap and automatic DHCP on an emulated e1000 NIC, then runs `scripts/install-test.py`: installs to a sparse disk, reboots the installed system, logs in over serial as root, and checks fstab, `/boot`, accounts, zram and `dive`.
5. On pushes to `main`, the binary repository is force-synced to the `pkg-repo` branch.

## Project pulse

<div align="center">
  <p>
    <a href="https://github.com/monoyuh/kelp/stargazers"><img src="https://img.shields.io/github/stars/monoyuh/kelp?style=for-the-badge&labelColor=0b201a&color=1f9d6b&logo=github" alt="GitHub stars"></a>
    <a href="https://github.com/monoyuh/kelp/forks"><img src="https://img.shields.io/github/forks/monoyuh/kelp?style=for-the-badge&labelColor=0b201a&color=1f9d6b&logo=github" alt="GitHub forks"></a>
    <a href="https://github.com/monoyuh/kelp/graphs/contributors"><img src="https://img.shields.io/github/contributors/monoyuh/kelp?style=for-the-badge&labelColor=0b201a&color=1f9d6b" alt="Contributors"></a>
    <a href="https://github.com/monoyuh/kelp/issues"><img src="https://img.shields.io/github/issues/monoyuh/kelp?style=for-the-badge&labelColor=0b201a&color=1f9d6b" alt="Open issues"></a>
  </p>
  <a href="https://github.com/monoyuh">
    <img src="https://github-profile-summary-cards.vercel.app/api/cards/profile-details?username=monoyuh&theme=github_dark" alt="monoyuh GitHub profile summary" width="82%">
  </a>
  <br><br>
  <a href="https://github.com/monoyuh/kelp/commits/main">
    <img src="https://github-readme-activity-graph.vercel.app/graph?username=monoyuh&theme=github-compact&hide_border=true&custom_title=Kelp%20Linux%20activity%20(monoyuh)" alt="Kelp Linux activity graph" width="92%">
  </a>
</div>

## Repository layout

```text
toolchain/        from-source glibc cross-toolchain build script
config/           pinned versions, source checksums, kernel config generator
packages/         one directory per package: meta.env + build.sh
base/overlay/     files shipped by kelp-base (/etc, /root)
dive/             Rust package manager
init/             Rust PID 1 + service supervisor
install/          Rust disk installer
scripts/          kernel/package/ISO builds, repo index, QEMU smoke test
.github/          CI workflows (build + toolchain cache warmer)
docs/             architecture notes, packaging guide, assets
ROADMAP.md        what comes after the base system
```

## Docs

- [Architecture](docs/architecture.md) — build pipeline, init, installer, `dive` internals
- [Packaging](docs/packaging.md) — writing recipes, building `.prg` packages and mirroring `pkg-repo`
- [Kernel tuning](docs/kernel-tuning.md) — BORE/-O3 patches, config knobs and runtime sysctls
- [0.6 X11 plan](docs/x11-stack.md) — X11 dependency order, underterm/IceWM milestones
- [Firefox dependency plan](docs/firefox-stack.md) — GTK3/NSS/ICU layers for the 0.6 browser
- [Flatpak stack](docs/flatpak.md) — optional Flatpak, libostree, bubblewrap and runtime caveats
- [Desktop launchers](docs/launchers.md) — optional dmenu and rofi packages and IceWM/underterm usage
- [Switching from Alpine](docs/from-alpine.md) — command map and design differences
- [Roadmap](ROADMAP.md) — from solid base to X11/IceWM desktop and Wine/Steam

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
