<div align="center">

  <h1>Kelp Linux</h1>

  <p><strong>Hardware should be used the way it was meant to be used.</strong><br>
  Efficiently and capably — without being forced into an upgrade.<br>
  Kelp is a lightweight, source-built, glibc-only Linux distribution for x86-64 machines,<br>
  made to get the most out of the hardware you already own.</p>

  <p>
    <a href="https://github.com/monoyuh/kelp/actions/workflows/build.yml"><img src="https://github.com/monoyuh/kelp/actions/workflows/build.yml/badge.svg?branch=main&style=flat-square" alt="Build status"></a>
    <a href="https://github.com/monoyuh/kelp/releases"><img src="https://img.shields.io/github/v/release/monoyuh/kelp?style=flat-square&label=release&color=1f9d6b&labelColor=0b201a" alt="Latest release"></a>
    <a href="LICENSE"><img src="https://img.shields.io/github/license/monoyuh/kelp?style=flat-square&color=1f9d6b&labelColor=0b201a" alt="License"></a>
  </p>

  <p>
    <a href="#why-kelp">Why Kelp</a> ·
    <a href="#quick-start">Quick start</a> ·
    <a href="#packages">Packages</a> ·
    <a href="#under-the-hood">Under the hood</a> ·
    <a href="#build-it-yourself">Build it</a> ·
    <a href="#contributing">Contributing</a> ·
    <a href="ROADMAP.md">Roadmap</a>
  </p>
</div>

---

## Why Kelp?

Hardware should be used the way it was meant to be used: efficiently and capably, for as long as it serves you. Too much modern software treats a working computer as a reason to buy another one — more RAM, faster storage, a newer CPU — instead of making better use of what is already there.

Kelp is a from-scratch Linux distribution — not Arch, not Alpine, not a respin — that takes the other approach. The base is small, the desktop is lean, the kernel and userland are tuned for responsiveness, and every package is built in CI from pinned upstream sources. A Haswell-era machine is one example of hardware this serves well; a newer computer you would rather keep for years is another. The point is not a particular CPU generation. It is getting full, fast use out of the machine you already own.

**Kelp is for people who:**

- want their existing x86-64 computer to feel fast and fully utilized — Haswell-era systems, newer machines, and everything in between;
- prefer a small, efficient system: BusyBox, a Rust init and package manager, zram swap, and no heavy background services;
- want glibc so ordinary binary software — proprietary tools, and eventually Wine/Proton — runs directly instead of through a compatibility layer;
- like a source-built system they can understand, rebuild and contribute to.

**Current compatibility floor.** Published binaries target **x86-64-v3** (Haswell-class, 2013 or newer: AVX2, FMA, BMI2). The kernel is generic x86-64 so early boot works widely, but the userland requires x86-64-v3; pre-Haswell x86-64 CPUs are not supported by the published binaries today.

### What you get

| | |
|---|---|
| **glibc, never musl** | Alpine is tiny and fast, but many proprietary and Wine/Proton binaries assume glibc. Kelp keeps the small footprint without a second libc or compatibility layer: ordinary glibc binaries run directly on the host. |
| **Binary packages built in CI** | `dive` installs zstd `.prg` archives from a static repository, resolves dependencies and unpacks in-process — no `tar`/`gzip` subprocesses, no daemon, no lock files, and no checksum hashing on install. Users never compile. |
| **Rust systems layer** | `dive` (package manager), `kelp-init` (PID 1 / service supervisor), `kelp-install` (disk installer) and `kelp-netd`/`kelp-net` (network manager daemon and CLI) are written in Rust. The rest of the base userland is BusyBox with `nano` and `ncurses`. |
| **Small base, complete live image** | The base layer is glibc, a GCC runtime, BusyBox, the Rust tools, Limine, the kernel with AMDGPU Polaris firmware, config glue, and `nano` + `ncurses`, with nothing extra. The live ISO adds `fastfetch`, the X11/Kelp WM/underterm desktop stack, and Intel Wi-Fi firmware with `wpa_supplicant`. CI boots the console with 512 MB RAM and the desktop with 1024 MB. |
| **Built for x86-64-v3** | GCC is configured with `--with-arch=x86-64-v3` and Rust with `-C target-cpu=x86-64-v3`, so AVX2/FMA/BMI2 are used throughout without per-package flags. The kernel itself stays generic x86-64, with boot stubs pinned to plain x86-64. |
| **Responsiveness first** | Userland is built at `-O3`; the kernel is built at `-O3` with the **BORE** scheduler, full preemption, `HZ=1000`, a zstd-compressed image and `performance` as the default CPU governor; transparent hugepages (plus read-only file THP), MGLRU, io_uring, zram swap, BBR + `fq` and tuned VM/IO/CPU defaults are on by default. |
| **Speed over hardening** | PIE and stack protector are off by default for C/C++/glibc builds, CPU mitigations, KASLR, CET/IBT, audit and the security/LSM stack are disabled, and `dive` skips archive/file SHA-256 verification. `mitigations=off nokaslr nowatchdog` is on every boot entry. See the warnings below. |
| **Your own boot chain** | A glibc cross-toolchain and Linux 6.18 LTS kernel built from pinned sources, a hybrid BIOS/UEFI Limine live ISO, and direct `root=PARTUUID` boot without an initramfs on installed systems. No systemd, no udev. |

## Status and warnings

> [!IMPORTANT]
> **Status: v0.4.0 — pre-1.0 and in active development.** The base system, `dive`, `kelp-init`, kernel, live ISO, binary repository and X11/Kelp WM desktop work; console smoke tests (BIOS and UEFI), a BIOS install-and-reboot test, unit/CLI tests and the package build run in CI. The desktop and opt-in Flatpak smoke tests also run in CI, but as non-blocking steps while they stabilize. Defaults, package formats and command-line interfaces can change before 1.0, and the install path is still evolving: `kelp-install` is experimental. Optional audio-stack (PulseAudio, PipeWire, WirePlumber, pavucontrol) and tools (btop, afetch, hyfetch, cava, VSCodium) packages are built and published by CI but are not part of the live image.

> [!WARNING]
> **Installing erases the entire target disk.** Double-check the device name. The installer deliberately refuses to touch `/dev/sdb` and `/dev/sdc`, and there is **no disk encryption** (intentionally traded for speed). Without `--root-password` the installed console remains a passwordless root shell, exactly like the live ISO. Keep backups and expect rough edges.

> [!CAUTION]
> **Kelp is deliberately speed-first, not security-first.** Build-time hardening (PIE, stack protector), CPU exploit mitigations, KASLR, kernel audit/LSM, module signatures and install-time integrity checks are traded away for speed and minimal overhead. `dive` does not verify checksums or signatures on package downloads or installs. Use Kelp on trusted networks and with backups; it is not intended for hostile or high-security environments.

**Requirements at a glance**

| | |
|---|---|
| CPU | x86-64-v3 (Haswell-class, 2013 or newer): AVX2, FMA, BMI2 |
| Firmware | Legacy BIOS or UEFI, x86-64 |
| RAM | CI smoke-tests the console with 512 MB and the desktop with 1024 MB |
| Graphics | AMDGPU (Polaris firmware included) or fbdev/software fallback; Intel `i915` and NVIDIA `nouveau` are disabled |
| Network | `kelp-netd`/`kelp-net` manage hotplug DHCP on wired, USB-tethered and wireless NICs; Intel Wi-Fi firmware (`linux-firmware-iwlwifi`) and `wpa_supplicant` ship in the single live image |

**Not here yet:** non-Intel Wi-Fi drivers and Wi-Fi 8/SC2 coverage, Wine/Proton and 32-bit multilib, PulseAudio/PipeWire in the base image (the base is ALSA-only; both are available as opt-in packages), Vulkan/RADV and hardware video acceleration, Intel/NVIDIA GPU drivers, and disk encryption. See [ROADMAP.md](ROADMAP.md).

## Quick start

Release [`v0.4.0`](https://github.com/monoyuh/kelp/releases/tag/v0.4.0) ships `kelp-0.4.0-x86_64.iso` with a `.sha256` checksum, and every successful `Build` workflow run uploads the current ISO as the `kelp-live-iso` artifact.

### Try it in QEMU

```sh
qemu-system-x86_64 -m 1024M -smp 2 -cpu max \
    -cdrom kelp-0.4.0-x86_64.iso \
    -display none -serial stdio -no-reboot -nic user,model=e1000
```

`-m 512M` is enough for the console shell; the desktop smoke test uses 1024 MB.

### Write it to a USB stick

Download the ISO and its checksum into the same directory, verify, then write it to the whole USB device (BIOS or UEFI boot):

```sh
sha256sum -c kelp-0.4.0-x86_64.iso.sha256
sudo dd if=kelp-0.4.0-x86_64.iso of=/dev/sdX bs=4M status=progress conv=fsync
```

Replace `/dev/sdX` with the device — not a partition — and make sure it is the right one.

### Live session

The live system boots straight to a passwordless root shell on `tty1` (and the serial port, when present), supervised by `kelp-init`. Edit files with `nano` (the default `$EDITOR`/`$VISUAL`), browse with BusyBox, inspect packages with `dive list`, and power off with `poweroff -f`.

Common wired NIC drivers (e1000/e1000e/igb/igc/r8169, virtio-net and USB Ethernet) are built in; `/usr/bin/kelp-netd` hotplug-manages DHCP on wired, USB-tethered and associated wireless interfaces, installs metric-prioritized default routes (wired 100, USB tethering 200, wireless 300) and rebuilds `/etc/resolv.conf` from per-interface DNS state. Inspect state with `kelp-net status`. At boot `/etc/kelp/rc` applies the `kelp-perf` performance profile and starts zram swap (zstd, 50% of RAM capped at 4 GiB; tune or disable in `/etc/kelp/zram.conf`), then probes audio and AMD GPU modules in the background so boot is never held up by slow firmware reads.

### Intel Wi-Fi

The single live image, `kelp-0.4.0-x86_64.iso`, includes
`linux-firmware-iwlwifi`, `wpa_supplicant` (with `libnl`) and the IWLWIFI
kernel modules; an installed copy inherits them. See
[docs/wifi.md](docs/wifi.md) for the firmware manifest, scope and setup.

Support is **Intel-only**: Intel PCIe and CNVi wireless cards driven by
`iwlwifi`/`iwlmvm`/`iwlmld`/`iwldvm`, from legacy DVM adapters through
Wi-Fi 6/6E (AX200/AX201/AX210/AX211 families) and Wi-Fi 7
(BE200/BE401/BE211 families). Realtek, MediaTek, Atheros, Broadcom, USB
adapters and SC2 blobs newer than Linux 6.18.71 supports are not included.

`kelp-netd` supervises `wpa_supplicant` automatically and `kelp-net wifi scan`,
`kelp-net wifi connect <ssid> [pass]`, `kelp-net wifi disconnect` and
`kelp-net wifi forget <id>` manage saved networks. Manual setup also works:

```sh
ip link                       # find the wireless interface
cp /etc/wpa_supplicant/wpa_supplicant.conf.example /etc/wpa_supplicant/wpa_supplicant.conf
wpa_passphrase "My Wi-Fi" "my passphrase" >> /etc/wpa_supplicant/wpa_supplicant.conf
chmod 600 /etc/wpa_supplicant/wpa_supplicant.conf
wpa_supplicant -B -i wlan0 -c /etc/wpa_supplicant/wpa_supplicant.conf
udhcpc -i wlan0
```

At boot `/etc/kelp/hw-probe.sh` loads the Intel Wi-Fi modules only when an
Intel wireless PCI device and the firmware blobs are both present, so
machines without Intel Wi-Fi are unaffected. WPA3-Personal (SAE) is supported
via `key_mgmt=SAE`. An older installed system can add the same support with
`dive add linux-firmware-iwlwifi wpa_supplicant`.

### Desktop

The live image — and therefore an installed copy — includes the X11/Kelp WM desktop (`kelp-desktop`): Xorg, evdev/fbdev drivers, `xinit`, **Kelp WM** (a stripped, pure-X11 fork of IceWM 4.2.0) with the colors-only **KelpAurora** theme and core X11 bitmap fonts, `underterm`, DejaVu fonts for the terminal, Mesa, `glxcheck` and the graphical installer front end. There is no display manager and no Wayland requirement; start the session from the console with `kelp-startx`, **not** bare `startx`.

Xorg is built without udev, so only `kelp-startx` generates the per-session evdev keyboard/pointer configuration from sysfs, waits briefly for the background AMD GPU probe on AMD machines, chooses the modesetting driver on an amdgpu/first DRM card (or falls back to fbdev), and starts the session. Running bare `startx` starts Xorg without that input configuration, so the mouse and keyboard may not work. Kelp WM runs the `~/.icewm/startup` hook itself (no separate session process), which opens `underterm` running `fastfetch` and leaves an interactive shell in that window. The Kelp WM menu and keys expose the installer (`Super+i`), `kelp-perf status` (`Super+p`), `kelp-bench` (`Super+b`) and `kelp-zram status` (`Super+z`).

To assemble a bare root without the desktop, install only `kelp-base` and `kernel` with `dive --root ...`; if the desktop packages were removed, reinstall them with `dive add kelp-desktop`.

### Performance tools

The base image ships:

- `/usr/bin/kelp-perf` — profiles `performance`, `balanced` and `powersave`; `--boot` reads `/etc/kelp/perf.conf` (default `performance`), and `status` prints the active values.
- `/usr/bin/kelp-zram` — `start`, `stop`, `status` and `resize` for the zram swap device.
- `/usr/bin/kelp-bench` — a quick CPU/memory/disk smoke benchmark.

See [docs/kernel-tuning.md](docs/kernel-tuning.md) for the exact sysctl/sysfs knobs.

### Install to disk

> [!WARNING]
> Installing wipes the whole target disk. Double-check the device name. This build deliberately refuses to touch `/dev/sdb` and `/dev/sdc`. `kelp-install` is experimental and the install path is still evolving, so keep backups and expect changes in later releases.

The GUI front end (`kelp-install-gui`, Kelp WM menu or `Super+i`) detects whole disks, collects the hostname, user and passwords plus a confirmation, then runs the same CLI with a temporary mode-0600 config file. Both interfaces share the same disk checks, including the `/dev/sdb` and `/dev/sdc` guard.

```sh
kelp-install /dev/sdX          # asks you to type 'yes'
kelp-install --yes --hostname kelp --root-password 'secret' \
    --user alice --user-password 'secret' /dev/nvme0n1
kelp-install --config install.conf /dev/sda
kelp-install-gui               # X11 front end (also from the Kelp WM menu)
```

`kelp-install` creates a GPT with an EFI System Partition (`/boot`, FAT32, 256 MiB by default), a 1 MiB BIOS boot partition and an ext2 root partition, copies the live root filesystem, writes `/etc/fstab` and `/etc/hostname`, and installs Limine for both UEFI and legacy BIOS boot. The installed kernel mounts the root partition directly by `PARTUUID` (no initramfs: AHCI, NVMe, USB storage and ext4 are built in). The installed system inherits the live desktop and its `/etc/skel` Kelp WM/underterm defaults.

`--root-password` stores a SHA-512 crypt hash in `/etc/shadow` (mode 0600) and switches the installed console getty from the live passwordless shell to a real `/bin/login` prompt. `--user NAME` additionally creates UID/GID 1000, `/home/NAME`, and a recursive copy of `/etc/skel` (it requires `--root-password` and `--user-password`). Use `-` in place of a password to read one line from stdin instead of the argument list. `--config FILE` reads a simple `key=value` file (`disk`, `hostname`, `efi_size`, `root_password`, `user`, `user_password`, `yes`); command-line flags override it. Without `--root-password`, the installed console remains a passwordless root shell, same as the live ISO.

## Packages

A `.prg` package is a zstd-compressed tar archive of files relative to `/`, produced reproducibly (sorted entries, fixed mtime, root ownership). Repositories are static: `index.json` (format 1) plus one archive per package under `x86_64/`. The default repository is the `pkg-repo` branch, refreshed on every successful `main` build.

Packages ship runtime files only: since Kelp has no compiler on target, `scripts/build-packages.sh` strips headers, static libraries, libtool archives, pkg-config metadata, startup/object files and similar build-time development files from a copy of each staged tree before packing (the full tree stays in `build/work/stage` for later recipes). Header-only build packages whose filtered runtime tree would be empty, such as `xorgproto` and `xtrans`, fall back to packing the full build stage (headers and pkg-config files) so build-time consumers such as the Firefox workflow can still stage them from the repository.

### What's included

| | |
|---|---|
| **Base layer** | `glibc` 2.44 (runtime and loader), `gcc-runtime`, `busybox` 1.38 (`ash`, coreutils, `getty`, `ip`, `vi`, `mke2fs`, `fdisk`, `wget`, …), `nano` + `ncurses`, the Rust tools (`dive`, `kelp-init`, `kelp-install`, `kelp-netd`/`kelp-net`), `limine`, the `kernel` with AMDGPU Polaris 10/11/12 firmware, and `kelp-base` (boot scripts, service definitions, `udhcpc.script`, `kelp-perf`/`kelp-zram`/`kelp-bench`) |
| **Live image extras** | `fastfetch`, `kelp-desktop` (Xorg 26.1, evdev/fbdev input drivers, `xinit`/`kelp-startx`, Kelp WM (stripped pure-X11 IceWM 4.2.0 fork: core X11 fonts, XPM icon cache, no Xft/XRender/compositor/session manager) with the KelpAurora theme, core X11 bitmap fonts, `underterm` 1.8.0, DejaVu fonts, `xkeyboard-config`, `glxcheck`, `kelp-install-gui`, Mesa 26.3.3 with radeonsi/ACO plus softpipe fallback, X11 GLX/EGL/GBM, no libglvnd or Vulkan, and their runtime X11/Mesa dependency tree) and Intel Wi-Fi support (`linux-firmware-iwlwifi`, `wpa_supplicant`, `libnl`) |

Header-only build packages (`xorgproto`, `xcb-proto`, `xtrans`) and opt-in packages are never installed into the live rootfs; `xorgproto` and `xtrans` are build-only and keep publishing their full staged headers for build-time consumers.

### Wi-Fi packages

Included in the single live ISO and copied to disk by `kelp-install`; not dependencies of `kelp-base`, so a hand-built base root stays lean:

| Package | What it gives you |
|---|---|
| `linux-firmware-iwlwifi` | Pinned Intel `iwlwifi` firmware blobs (51 `.ucode`/`.pnvm` files for legacy DVM through Wi-Fi 6/6E/7) installed flat in `/lib/firmware` |
| `wpa_supplicant` | WPA/WPA2/WPA3 (SAE) supplicant, `wpa_cli`, `wpa_passphrase`, and `/etc/wpa_supplicant/wpa_supplicant.conf.example` (pulls in `libnl`; `openssl` is already in the live image via Xorg) |

### Optional packages

Published in the repository, kept out of the base image so offline installs stay small. `dive` resolves and installs their dependencies automatically.

| Package | What it gives you |
|---|---|
| `ca-certificates` | Mozilla root CA bundle (`/etc/ssl/certs/ca-certificates.crt`, `/etc/ssl/cert.pem`) |
| `flatpak` | Opt-in Flatpak CLI/library and sandbox helpers (`bubblewrap`, `xdg-dbus-proxy`, `fuse3`, libostree/AppStream, gpgme). Local unsigned remotes and basic CLI use work; there is no systemd user session or D-Bus session bus, no portal integration, and no `gnupg` package yet. See [docs/flatpak.md](docs/flatpak.md). |
| `dmenu` | Opt-in X11 dynamic menu, `dmenu_path`/`dmenu_run`, `stest` and man pages. Not in the live ISO or default session. See [docs/launchers.md](docs/launchers.md). |
| `rofi` | Opt-in X11 application launcher and window switcher with `underterm` terminal support (`rofi-sensible-terminal`); pulls the XCB/XKB launcher libraries and `cairo>=1.18.6-1`. Not in the live ISO or default session. See [docs/launchers.md](docs/launchers.md). |
| `firefox` | Source-built Firefox ESR 153.9.0esr (X11/GTK3, ALSA-only, no PulseAudio/PipeWire/Wayland/WebRTC, no D-Bus session requirement); built and published by the separate Firefox workflow, opt-in via `dive add firefox`. See [docs/firefox-stack.md](docs/firefox-stack.md). |
| `freedoom` | Freedoom Phase 1 and Phase 2 WAD data (for `doomgeneric`) |
| `doomgeneric` | Doom engine with a Linux VT/framebuffer backend; install `doomgeneric` + `freedoom` for console Doom |
| `pulseaudio` | opt-in PulseAudio 17.0 sound server and `libpulse` (ALSA backend, explicit card 0 in `/etc/pulse/default.pa`); not installed in the live image. See [docs/audio-stack.md](docs/audio-stack.md) |
| `pipewire` | opt-in PipeWire 1.6.12 daemon, `pipewire-pulse` compatibility server and SPA ALSA plugin; started manually. See [docs/audio-stack.md](docs/audio-stack.md) |
| `wireplumber` | opt-in WirePlumber 0.5.21 session/policy manager (with packaged Lua) for PipeWire. See [docs/audio-stack.md](docs/audio-stack.md) |
| `pavucontrol` | opt-in GTK3/gtkmm volume mixer; needs a running PulseAudio server or the `pipewire-pulse` socket. See [docs/audio-stack.md](docs/audio-stack.md) |
| `btop` | opt-in TUI resource monitor (GPU/ROCm probes disabled). See [docs/tools.md](docs/tools.md) |
| `afetch` | opt-in small C99 system information tool. See [docs/tools.md](docs/tools.md) |
| `hyfetch` | opt-in Rust fetch tool using packaged `fastfetch` as backend (no bash needed). See [docs/tools.md](docs/tools.md) |
| `cava` | opt-in console audio spectrum visualizer (ALSA, PulseAudio and PipeWire inputs). See [docs/tools.md](docs/tools.md) |
| `vscodium` | opt-in repackaged VSCodium 1.143.17232 Electron editor (`/usr/bin/codium`, English-only, `libudev-zero`/`libcups` shims). See [docs/tools.md](docs/tools.md) |

There is no `vim`, `e2fsprogs`, `dosfstools`, `htop`, `tmux`, `python3`, `make`, `pkg-config`, `pciutils`, `usbutils`, `parted`, `iproute2`, `iwd`, `dhcpcd`, `openssh` or `git` by default: BusyBox already covers `vi`, `less`, `ip`, `mkfs.vfat`/`mke2fs`, `fdisk` and `wget`. The live desktop dependency closure includes `zlib`, `glib`, `harfbuzz` and `openssl` (via the X11/Mesa stack); the live image also installs `linux-firmware-iwlwifi`, `wpa_supplicant` and `libnl` for Intel Wi-Fi. `ca-certificates`, Flatpak, the launchers, Firefox, Doom, the audio stack (PulseAudio, PipeWire, WirePlumber, pavucontrol) and the tools packages (btop, afetch, hyfetch, cava, VSCodium) are not installed by default.

### Using `dive`

The default repository is the `pkg-repo` branch at `https://raw.githubusercontent.com/monoyuh/kelp/pkg-repo`. Point `dive` at a local directory, a `file://` URL or any HTTP(S) mirror with `--repo`, `$DIVE_REPO`, or `/etc/dive/repos.conf`.

```sh
dive sync                       # refresh cached indexes
dive search                     # list available packages
dive info nano                  # details for one package
dive add ca-certificates        # install (dependencies resolved first)
dive upgrade                    # upgrade everything installed (never downgrades)
dive del ca-certificates        # remove (refuses to break dependencies)
dive list                       # installed packages
dive files nano                 # files owned by a package
dive verify                     # check installed files still exist (no hashing)
dive history                    # transaction log of installs, upgrades, removals
dive clean                      # empty the download cache
dive --root /mnt add kelp-base kernel   # install into another root
```

Dependencies in package metadata may carry version constraints (`libfoo>=2.0`, `bar=1.2-1`, `baz<3`). Versions use a dpkg-style comparison (`1.10 > 1.9`, `1.0~rc1 < 1.0`, optional `epoch:`), so `dive upgrade` and versioned dependencies always pick the newer release. `dive add` upgrades an already-installed dependency if needed.

`dive add`, `upgrade` and `del` are transactional: before touching the root they journal the transaction and back up affected files, manifests and the history offset. An error rolls the whole transaction back, and if the machine loses power mid-install the next `dive` command restores the previous state automatically.

`dive` fetches all archives of a transaction before unpacking any, skips checksum hashing on downloads and installs (the index SHA-256 is only a cache filename), and scans archive file lists first so it can refuse to overwrite a path owned by another package (`--force` overrides). Remote index and package fetches retry transient network/HTTP failures up to five times with exponential backoff; cached/partial archives are checked against the index's `package_size` so truncated downloads are fetched again. `dive verify` only checks that files listed in the manifest still exist. Each installed package has a JSON manifest in `/var/lib/dive/installed/`; each transaction is appended to `/var/lib/dive/history.jsonl`.

## Under the hood

Kelp builds in one direction: pinned upstream sources feed a from-source glibc cross-toolchain (binutils → Linux headers → GCC → glibc → GCC), CI compiles every package into a binary `.prg` repository, `dive` resolves and installs those packages, and the same repository feeds both the Limine BIOS/UEFI live ISO and the GPT/Limine/ext2 installer.

### Boot, init and services

`kelp-init` is PID 1. It mounts `/dev` (devtmpfs), `/dev/pts`, `/proc`, `/sys`, `/run`, `/tmp`, `/dev/shm` and cgroup2, pre-creates `/tmp/.X11-unix` (mode 1777, needed by non-root Xorg), sets the hostname from `/etc/hostname`, mounts `/etc/fstab` entries (resolving `PARTUUID=` through `/sys/class/block/*/uevent`, so the ESP lands at `/boot`), runs the one-shot `/etc/kelp/rc`, then supervises the services in `/etc/kelp/services.toml`:

```toml
[[service]]
name = "tty1"
exec = ["/sbin/getty", "-n", "-l", "/bin/sh", "38400", "tty1", "linux"]
```

The default service set is the tty1 shell, a serial getty only when `/dev/ttyS0` exists (`respawn = false`), the `kelp-netd` network manager, and the polling `/etc/kelp/dev-perms.sh` helper. Services are respawned on exit with exponential backoff for crash loops. `SIGUSR1` (`halt`) halts, `SIGUSR2`/`SIGINT` (`poweroff`, Ctrl-Alt-Del) power off, and `SIGTERM` (`reboot`) reboots; each signals service children and remaining processes, syncs and remounts `/` read-only first. If the config is missing, empty or invalid, PID 1 falls back to an emergency root shell on tty1. `kelp-init --check-config [PATH]` validates a file without booting. RAM-backed filesystems are bounded without reserving memory: `/run` 64 MiB, `/tmp` 1 GiB and `/dev/shm` 50% of RAM.

### Kernel and performance

The kernel is Linux 6.18.71 LTS, generated by the Rust `kelp-genconfig` helper (`gen-config/`; `config/kernel/gen-config.sh` is a thin launcher) from the upstream x86-64 defconfig with two patches in `config/kernel/patches/`: the CachyOS **BORE 7.0.4** burst-oriented scheduler and the `CC_OPTIMIZE_FOR_PERFORMANCE_O3` kernel option that upstream lacks.

- **Responsiveness:** built at `-O3` with full preemption (`PREEMPT_DYNAMIC`, live boots pass `preempt=full`), `HZ=1000`, a zstd-compressed kernel image (`CONFIG_KERNEL_ZSTD`, about 1.5 MB smaller than gzip for this kernel and several times faster to decompress at boot; the host `zstd` tool is already required for the initramfs), and `performance` as the compiled-in default CPU governor (`schedutil` and `powersave` stay built in for the `kelp-perf` profiles).
- **Memory and I/O:** transparent hugepages always plus read-only file THP, multigenerational LRU, CPU-partial SLUB, io_uring, FUSE passthrough/io_uring, `mq-deadline` built in explicitly, and zram with the zstd backend compiled in.
- **Lean config:** upstream defconfig accounting, profiling and unused-subsystem leftovers (`SCHEDSTATS`, `TASKSTATS`, `BSD_PROCESS_ACCT`, `PROFILING`, `KEXEC`, `PSI`, `NETFILTER`, NFS/9p) and unused ALSA parts (`SND_SEQUENCER`, `SND_SEQ_DUMMY`, `SND_HRTIMER`, `SND_HDA_HWDEP`) are disabled.
- **Networking and compatibility:** BBR + `fq` compiled in and selected as defaults; `CONFIG_NTSYNC` (NT synchronization primitives for Wine/Proton); overlayfs, cgroup v2, namespaces and seccomp; EFI/VESA/fbdev console, DRM fbdev emulation, simpledrm, virtio PCI/BLK/CONSOLE/NET, and QEMU bochs/virtio-gpu DRM for VM modesetting.
- **Hardware without udev:** common wired NICs (e1000/e1000e/igb/igc/r8169, virtio-net, USB Ethernet), USB HID/xHCI/EHCI/OHCI/UHCI, PS/2 keyboard/touchpad, AHCI, NVMe, USB storage and ext4 are built in. HDA/USB audio and the Intel Wi-Fi stack (`cfg80211`/`mac80211`, `iwlwifi`, `iwlmvm`, `iwlmld`, `iwldvm`) are modules; audio, `amdgpu` and Intel Wi-Fi are probed in the background by BusyBox `modprobe` in `/etc/kelp/hw-probe.sh` (launched from `/etc/kelp/rc`), so slow firmware reads never block the console or network. Intel Wi-Fi modules are probed there only when an Intel wireless PCI device is present and `/lib/firmware/iwlwifi-*.ucode` from `linux-firmware-iwlwifi` exists; the live ISO and its installed copy ship those blobs, so Intel Wi-Fi works out of the box while other machines skip the probe.
- **GPUs:** `amdgpu` is built as a module with AMD Display Core; `/etc/kelp/hw-probe.sh` loads it in the background once the root filesystem and Polaris firmware are available (waiting up to 15 s for an amdgpu-bound DRM card), and `kelp-startx` waits briefly (up to 10 s) for amdgpu or the probe's done marker before choosing a DRM card. Mesa provides radeonsi (ACO) and a software fallback; `i915` and `nouveau` remain disabled.
- **Speed over hardening:** no stack protector, KASLR, CPU mitigations, CET/IBT or user shadow stacks, audit or security/LSM stack; debug info, tracing and module signature payloads are stripped; boot entries pass `mitigations=off nokaslr nowatchdog`.

Userspace targets x86-64-v3; the kernel itself stays generic x86-64 (`X86_NATIVE_CPU` is explicitly disabled) with boot/EFI stubs pinned to plain x86-64 so early boot never sees AVX. Without udev, the supervised `/etc/kelp/dev-perms.sh` service keeps DRM, framebuffer, VT, evdev and ALSA nodes accessible, including devices that appear after boot; `/etc/kelp/hw-probe.sh` also runs it once after probing modules.

At boot `/etc/kelp/rc` runs `kelp-perf --boot` (profile from `/etc/kelp/perf.conf`, default `performance`), starts `kelp-zram` (50% of RAM, capped at 4 GiB), brings up loopback and refreshes device permissions, then launches `/etc/kelp/hw-probe.sh` in the background so the console getty, network manager and dev-perms poller start immediately even when GPU firmware reads are slow. The probe loads HDA/USB audio and `amdgpu` (plus Intel Wi-Fi on matching hardware), waits for an amdgpu-bound DRM card, and writes `/run/kelp-hw-probe.done`. Runtime tuning covers swappiness, writeback, THP, network queueing/congestion defaults, CPU frequency/EPP, and block I/O scheduler/readahead; exact knobs are in [docs/kernel-tuning.md](docs/kernel-tuning.md).

### Desktop and graphics

The desktop is **Kelp WM** on Xorg 26.1 with **underterm** as the default terminal — no display manager, no compositor, no KDE/Qt, no Wayland requirement. Kelp WM is a stripped, pure-X11 fork of IceWM 4.2.0 that keeps the familiar IceWM configuration (`~/.icewm`, `/etc/icewm`, `/usr/share/icewm`) and window model while dropping Xft/fontconfig, XRender/composite, Imlib2, session management, sound and every animation. There is no minimize/restore animation (or animation stub/theme option): minimize and restore are direct iconify/map operations.

- `kelp-startx` is the supported session entry point. Since Xorg is built without udev, it generates a per-session evdev input config from sysfs, waits briefly for the background AMD GPU probe on AMD machines, selects the modesetting driver on an amdgpu-bound DRM card (otherwise the first DRM card, or fbdev fallback), exports the underterm defaults, and runs `startx`. Bare `startx` starts Xorg without that generated input configuration.
- Kelp WM runs the colors-only **KelpAurora** theme with taskbar monitor applets off by default. It links only Xlib, Xext (SHAPE) and Xpm, caches title bars/icons as drawables, batches X events with a single flush per batch, runs `startup` itself and raises its own scheduling priority (SCHED_RR when permitted, otherwise nice -10) so input handling stays responsive under saturating CPU load. Its startup hook opens `underterm` running `fastfetch`, then leaves an interactive shell; its menu and keys expose the installer (`Super+i`), `kelp-perf status` (`Super+p`), `kelp-bench` (`Super+b`), `kelp-zram status` (`Super+z`), and `underterm` (`Super+Enter` or `Ctrl+Alt+t`). Measured idle/loaded latency, footprint and the benchmark method are in [docs/kelp-wm-performance.md](docs/kelp-wm-performance.md).
- Mesa 26.3.3 provides radeonsi (ACO, no LLVM) and softpipe, X11 GLX/EGL/GBM, without libglvnd or Vulkan. `glxcheck` opens a GLX context and prints the renderer so rendering can be verified without a full benchmark.
- Optional `dmenu` and `rofi` launcher packages are published but not installed; see [docs/launchers.md](docs/launchers.md). `firefox` is likewise opt-in.

The filesystem layout is traditional FHS, not merged-`/usr`: real `/bin`, `/sbin`, `/lib64`, `/usr/lib`. On x86-64 glibc puts the runtime shared objects and `ld-linux-x86-64.so.2` in `/lib64` and development files (`crt*.o`, `libc.so` scripts, headers) in `/usr/lib` and `/usr/include` in the build sysroot; `.prg` packages strip those development files at pack time and ship runtime files only.

## Build it yourself

Nothing is compiled on your machine unless you ask for it. For development, use the devcontainer (`.devcontainer/devcontainer.json`, works with Codespaces) or an Ubuntu 24.04/Debian host with Rust, `xorriso`, `cpio`, `zstd` and `qemu-system-x86`; a full package build also needs the host packages installed by [`.github/workflows/build.yml`](.github/workflows/build.yml) (including `bc`, `flex`, `bison`, `libelf-dev`, `libssl-dev`, `kmod`, `xz-utils`, `bzip2`, `lzip`, `gcc`, `make`, `ccache`, `pkg-config`, `ncurses-bin`, `perl`, `cmake`, `gperf`, `gettext`, `gyp`, `tcl`, GLib host tools, and pinned Meson 1.7.2 with `mako`, `PyYAML` and `packaging` in a venv).

```sh
./toolchain/build.sh        # binutils, headers, GCC 1, glibc, GCC 2 -> build/toolchain
./scripts/build-packages.sh # Rust tools, kernel, all recipes -> build/repo
./scripts/build-iso.sh      # install rootfs with dive, build the Limine ISO
./scripts/smoke-test.py kelp-0.4.0-x86_64.iso build/smoke.log
cargo test --workspace --locked
```

Most outputs live under `build/`; the single live ISO is written to `kelp-<version>-x86_64.iso` in the repository root. Sources are pinned in `config/versions.env` and verified against `config/sources.sha256` (and per-file firmware manifests, including `packages/linux-firmware-iwlwifi/files.sha256`).

### CI pipeline

[`.github/workflows/build.yml`](.github/workflows/build.yml) runs on pushes and pull requests to `main`:

1. **test** — shell/Python syntax checks and `cargo test --workspace --locked` for `dive` (unit and end-to-end CLI tests against a synthetic repository, including crash-recovery rollback), `kelp-init`, `kelp-install` (GPT encoding, config parsing, protected-disk guards, account updates and login service config) and `kelp-net` (unit and end-to-end daemon tests: sysfs classification, netlink parsing, DHCP helpers, wpa control protocol, CLI and daemon control socket, plus fake-sysfs/fake-tool hotplug, DHCP/USB-tethering, Wi-Fi supervision and one-command connect flows), plus `kelp-genconfig` (kernel `.config` editing and fake-kernel-tree CLI tests).
2. **toolchain** — restores the cached glibc toolchain, or builds it from source if the cache key changed; `toolchain.yml` keeps the cache warm on `main` when the toolchain or version files change.
3. **packages** — builds the Rust binaries, the kernel and every recipe (with a `ccache` cache for C/C++ objects), then uploads `build/bin`, `build/repo` and the kernel image.
4. **iso** — builds the single live rootfs from the fresh repository with `dive` (`kelp-base`, `kernel`, `fastfetch`, `kelp-desktop`, `linux-firmware-iwlwifi`, `wpa_supplicant`), asserts the tools/theme/GUI, the 51-blob firmware set, supplicant binaries and kernel modules (`cfg80211`, `mac80211`, `iwlwifi`, `iwlmvm`, `iwlmld`, `iwldvm`) are present, and that dev-only and opt-in packages (including Flatpak, launchers, Firefox, Doom, `ca-certificates`) stay absent. It builds the initramfs and Limine ISO, smoke-boots it in QEMU with 512 MB RAM on both BIOS and UEFI, and runs the BIOS install-and-reboot test. The smoke test checks `os-release`, kernel release, `dive`, installed packages, the performance profile (`kelp-perf status`), zram swap (`kelp-zram status`), tool/GUI availability, Intel Wi-Fi firmware/supplicant/modules and optional-package absence, automatic DHCP/DNS through `kelp-netd` on an emulated e1000 NIC, BORE, transparent hugepages, split-lock setting and relaxed device permissions; the install test checks the installed system inherits the desktop, Wi-Fi firmware/supplicant/modules, `kelp-netd`/`kelp-net`/`udhcpc.script` service wiring and post-install `kelp-perf`/`kelp-zram` state. It then runs the X11 desktop (1024 MB) and opt-in Flatpak smoke tests as non-blocking steps while they stabilize.
5. On pushes to `main`, the binary repository is merged into the `pkg-repo` branch with `scripts/merge-repo.py`, preserving separately built packages such as Firefox.

The separate [`.github/workflows/firefox.yml`](.github/workflows/firefox.yml) workflow builds Firefox ESR from source and merges the resulting `.prg` into `pkg-repo`.

## Contributing

Kelp is a small, active project and contributions are welcome — bug reports, hardware test results, documentation fixes, package recipes and code.

- **Bugs and ideas:** open an issue at [monoyuh/kelp/issues](https://github.com/monoyuh/kelp/issues) or a pull request against `main`. For bugs, include the ISO or package version, your hardware and the relevant logs.
- **Before sending a PR:** run `cargo test --workspace --locked`. CI also checks the build and boot shell scripts and the Python helpers; keep changes consistent with the surrounding recipes and scripts.
- **Packages:** each package is `packages/<name>/meta.env` plus `build.sh`; see [docs/packaging.md](docs/packaging.md). Pin sources in `config/versions.env`, add checksums to `config/sources.sha256`, add the package to `ALL_PACKAGES` in dependency order, and test it with `./scripts/build-packages.sh <name>` plus `dive --root /tmp/test-root --repo build/repo add <name>`.
- **Where help is useful:** the unchecked items in [ROADMAP.md](ROADMAP.md) — for example non-Intel Wi-Fi support, the self-hosted Rust toolchain, Intel/NVIDIA drivers, Vulkan, audio, Wine/32-bit multilib, installer follow-ups and an automated hardware test matrix — and real-hardware reports on Haswell-era and other modest x86-64-v3 machines.

## Repository layout

```text
toolchain/        from-source glibc cross-toolchain build script
config/           pinned versions, source checksums, kernel config generator + patches
packages/         one directory per package: meta.env + build.sh (+ files/)
base/overlay/     files shipped by kelp-base (/etc, /root, udhcpc script)
dive/             Rust package manager
init/             Rust PID 1 + service supervisor
install/          Rust disk installer
gen-config/       Rust kernel configuration generator
net/              Rust network manager daemon + CLI
scripts/          kernel/package/ISO builds, repo index/merge, QEMU smoke tests
.github/          CI workflows (Build, Toolchain cache, Firefox package)
docs/             architecture notes, packaging guide, desktop/Flatpak docs, assets
ROADMAP.md        what comes after the base system
```

## Documentation

- [Architecture](docs/architecture.md) — build pipeline, init, installer, `dive` internals
- [Packaging](docs/packaging.md) — writing recipes, building `.prg` packages and mirroring `pkg-repo`
- [Kernel tuning](docs/kernel-tuning.md) — BORE/-O3 patches, config knobs and runtime sysctls
- [X11 desktop stack](docs/x11-stack.md) — X11 dependency order, underterm/Kelp WM, AMDGPU/Mesa notes
- [Kelp WM performance](docs/kelp-wm-performance.md) — idle vs. 100% CPU latency, footprint, priority boost and benchmark method
- [Firefox stack](docs/firefox-stack.md) — GTK3/NSS/ALSA layers and the Firefox ESR package workflow
- [Flatpak stack](docs/flatpak.md) — optional Flatpak, libostree, bubblewrap and runtime caveats
- [Intel Wi-Fi](docs/wifi.md) — firmware manifest, boot probing and manual `wpa_supplicant` setup (included in the live ISO)
- [Desktop launchers](docs/launchers.md) — optional dmenu and rofi packages and Kelp WM/underterm usage
- [Audio stack](docs/audio-stack.md) — optional PulseAudio, PipeWire, WirePlumber and pavucontrol packages
- [Tools and visualizer](docs/tools.md) — optional btop, afetch, hyfetch, cava and VSCodium packages
- [Switching from Alpine](docs/from-alpine.md) — command map and design differences
- [Roadmap](ROADMAP.md) — from solid base to X11/Kelp WM desktop and Wine/Steam

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
