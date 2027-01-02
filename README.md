<div align="center">

  <h1>Kelp Linux</h1>

  <p><strong>Small. Fast. Source-built.</strong><br>
  A glibc-only, source-built Linux distribution for low-end and Haswell-class x86-64 machines.<br>
  Rust systems layer (<code>dive</code>, <code>kelp-init</code>, <code>kelp-install</code>), BusyBox userland,
  CI-built <code>.prg</code> binary packages, and an X11/IceWM desktop with <code>underterm</code>.</p>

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
| **glibc, never musl** | Alpine is tiny and fast, but many proprietary and Wine/Proton binaries assume glibc. Kelp keeps the small footprint without a second libc or compatibility layer: ordinary glibc binaries run directly on the host. |
| **Binary packages built in CI** | `dive` installs zstd `.prg` archives from a static repository, resolves dependencies, and unpacks in-process — no `tar`/`gzip` subprocesses, no daemon, no lock files, and no checksum hashing on install. Users never compile. |
| **Rust systems layer** | `dive` (package manager), `kelp-init` (PID 1 / service supervisor), `kelp-install` (disk installer) and `kelp-netd`/`kelp-net` (network manager daemon and CLI) are memory-safe Rust. The base userland beyond that is BusyBox with `nano` and `ncurses`. |
| **Small base, complete live image** | The base layer is glibc, a GCC runtime, BusyBox, the Rust tools, Limine, the kernel with AMDGPU Polaris firmware, config glue, and `nano` + `ncurses`, with nothing extra. The live ISO adds `fastfetch`, the X11/IceWM/underterm desktop stack, and Intel Wi-Fi firmware with `wpa_supplicant`. CI smoke tests boot the console with 512 MB RAM and the desktop with 1024 MB. |
| **Haswell floor, built in** | GCC is configured with `--with-arch=x86-64-v3` and Rust with `-C target-cpu=x86-64-v3`, so AVX2/FMA/BMI2 are available throughout without per-package flags. The kernel itself stays generic x86-64, with boot stubs pinned to plain x86-64. |
| **Speed over hardening** | Performance is the first priority: PIE and stack protector are off by default for C/C++/glibc builds, userland is built at `-O3`, the kernel is built at `-O3` with the **BORE** scheduler, CPU mitigations, KASLR, audit and hardening checks disabled, and `dive` skips archive/file SHA-256 verification. `mitigations=off nokaslr nowatchdog` are on every boot entry. |
| **Your own boot chain** | Our own glibc cross-toolchain, Linux 6.18 LTS kernel, hybrid BIOS/UEFI Limine ISO, direct `root=PARTUUID` boot without an initramfs on installed systems. |

> [!NOTE]
> **Status: v0.4.0, active development.** The base system, package manager, init, kernel, live ISO, binary repository, and the X11 + **IceWM** desktop with **underterm** as the default terminal work and are tested in CI. The live session uses the lean **KelpAurora** IceWM rice and includes `kelp-perf` profiles, `kelp-zram` swap management, `kelp-bench`, and the small `kelp-install-gui` front end; `kelp-install` remains experimental (no disk encryption — intentionally traded for speed). `kelp-netd`/`kelp-net` provide zero-dependency hotplug DHCP for wired, USB-tethered and wireless NICs (through `wpa_supplicant`), and Intel Wi-Fi firmware (`linux-firmware-iwlwifi`) with `wpa_supplicant` ships in the single live image. Wine, PulseAudio and PipeWire are not in the base image yet; zram swap is enabled at boot, and `nano` is the default editor. The binary repository also carries opt-in Flatpak, `dmenu`/`rofi` launcher, Firefox ESR 153.9.0esr and Doom packages; header-only build packages and opt-in packages are not shipped in the live ISO. See [ROADMAP.md](ROADMAP.md). Kelp is deliberately **speed-first**: build-time hardening, exploit mitigations and install-time hash checks are traded away for speed and minimal overhead.

<div align="center">

## Quick start

Release [`v0.4.0`](https://github.com/monoyuh/kelp/releases/tag/v0.4.0) ships `kelp-0.4.0-x86_64.iso`, and every successful `Build` workflow run uploads the current ISO as the `kelp-live-iso` artifact.

```sh
qemu-system-x86_64 -m 1024M -smp 2 -cpu max \
    -cdrom kelp-0.4.0-x86_64.iso \
    -display none -serial stdio -no-reboot -nic user,model=e1000
```

`-m 512M` is enough for the console shell; the desktop smoke test uses 1024 MB. Or write the ISO to a USB stick for real hardware (BIOS or UEFI):

```sh
dd if=kelp-0.4.0-x86_64.iso of=/dev/sdX bs=4M status=progress conv=fsync
```

The live system boots straight to a passwordless root shell on tty1 and the serial port, supervised by `kelp-init`. Edit files with `nano` (the default `$EDITOR`/`$VISUAL`), browse with BusyBox, inspect packages with `dive list`, and power off with `poweroff -f`. Common wired NIC drivers (e1000/e1000e/igb/igc/r8169, virtio-net and USB Ethernet) are built in; `/usr/bin/kelp-netd` hotplug-manages DHCP on wired, USB-tethered and associated wireless interfaces, installs metric-prioritized default routes (wired 100, USB tethering 200, wireless 300) and rebuilds `/etc/resolv.conf` from per-interface DNS state. Inspect state with `kelp-net status`. At boot `/etc/kelp/rc` applies the `kelp-perf` performance profile and starts zram swap (zstd, 50% of RAM capped at 4 GiB; tune or disable in `/etc/kelp/zram.conf`).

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

The live image, and therefore an installed copy, includes the X11/IceWM desktop (`kelp-desktop`): Xorg, evdev/fbdev drivers, `xinit`, IceWM with the colors-only **KelpAurora** theme, `underterm`, DejaVu fonts, Mesa, `glxcheck`, and the graphical installer front end. There is no display manager and no Wayland requirement; start the session from the console with `kelp-startx`, **not** bare `startx`.

Xorg is built without udev, and only `kelp-startx` generates the per-session evdev keyboard/pointer configuration from sysfs, chooses the modesetting driver on an amdgpu/first DRM card (or falls back to fbdev), and starts the session. Running bare `startx` starts Xorg without that input configuration, so the mouse and keyboard may not work. IceWM's startup hook opens `underterm` running `fastfetch` and leaves an interactive shell in that window. The IceWM menu and keys expose the installer (`Super+i`), `kelp-perf status` (`Super+p`), `kelp-bench` (`Super+b`) and `kelp-zram status` (`Super+z`). To assemble a bare root without the desktop, install only `kelp-base` and `kernel` with `dive --root ...`; if the desktop packages were removed, reinstall them with `dive add kelp-desktop`.

### Performance and installer tools

The base image ships `/usr/bin/kelp-perf` (profiles `performance`, `balanced` and `powersave`; `--boot` reads `/etc/kelp/perf.conf`, default `performance`; `status` prints the active values), `/usr/bin/kelp-zram` (`start`, `stop`, `status`, `resize`) and `/usr/bin/kelp-bench` (a quick CPU/memory/disk smoke benchmark). See [docs/kernel-tuning.md](docs/kernel-tuning.md) for the exact sysctl/sysfs knobs.

### Install to disk

> [!WARNING]
> Installing wipes the whole target disk. Double-check the device name. This build deliberately refuses to touch `/dev/sdb` and `/dev/sdc`.

The GUI front end (`kelp-install-gui`, IceWM menu or `Super+i`) detects whole disks, collects the hostname/accounts and a confirmation, then runs the same CLI with a temporary mode-0600 config file. Both interfaces share the same disk checks, including the `/dev/sdb` and `/dev/sdc` guard.

```sh
kelp-install /dev/sdX          # asks you to type 'yes'
kelp-install --yes --hostname kelp --root-password 'secret' \
    --user alice --user-password 'secret' /dev/nvme0n1
kelp-install --config install.conf /dev/sda
kelp-install-gui               # X11 front end (also from the IceWM menu)
```

`kelp-install` creates a GPT with an EFI System Partition (`/boot`, FAT32), a 1 MiB BIOS boot partition and an ext2 root, copies the live root filesystem, writes `/etc/fstab` and `/etc/hostname`, and installs Limine for both UEFI and legacy BIOS boot. The installed kernel mounts the root partition directly by `PARTUUID` (no initramfs: AHCI, NVMe, USB storage and ext4 are built in). The installed system inherits the live desktop and its `/etc/skel` IceWM/underterm defaults.

`--root-password` stores a SHA-512 crypt hash in `/etc/shadow` (mode 0600) and switches the installed console getty from the live passwordless shell to a real `/bin/login` prompt. `--user NAME` additionally creates UID/GID 1000, `/home/NAME`, and a recursive copy of `/etc/skel`. Use `-` to read a password from stdin instead of the argument list. `--config FILE` reads a simple `key=value` file (`disk`, `hostname`, `efi_size`, `root_password`, `user`, `user_password`, `yes`); command-line flags override it. Without `--root-password` the installed console remains a passwordless root shell, same as the live ISO.

## Packages

A `.prg` package is a zstd-compressed tar archive of files relative to `/`, produced reproducibly (sorted entries, fixed mtime, root ownership). Repositories are static: `index.json` (format 1) plus one archive per package under `x86_64/`.

Packages ship runtime files only: since Kelp has no compiler on target, `scripts/build-packages.sh` strips headers, static libraries, libtool archives, pkg-config metadata, startup/object files and similar build-time development files from a copy of each staged tree before packing (the full tree stays in `build/work/stage` for later recipes). Header-only build packages whose filtered runtime tree would be empty, such as `xorgproto` and `xtrans`, fall back to packing the full build stage (headers and pkg-config files) so build-time consumers such as the Firefox workflow can still stage them from the repository.

### Core packages

| Package | What it gives you |
|---|---|
| `glibc` | glibc 2.44 runtime and loader |
| `gcc-runtime` | `libstdc++.so.6`, `libgcc_s.so.1` |
| `busybox` | `ash`, coreutils, `getty`, `ip`, `vi`, `mke2fs`, `fdisk`, `wget`, … (one binary, relative symlinks) |
| `dive` | the Rust package manager |
| `kelp-init` | Rust PID 1 and service supervisor (`/sbin/init`) |
| `kelp-install` | Rust disk installer (`/usr/bin/kelp-install`) |
| `kelp-net` | Zero-dependency Rust network manager: `kelp-netd` daemon and `kelp-net` CLI |
| `limine` | Limine host tool plus the `BOOTX64.EFI` and `limine-bios.sys` boot files (ISO-only CD boot images are not shipped) |
| `kernel` | Linux 6.18 LTS bzImage and stripped modules |
| `linux-firmware-amdgpu` | Polaris 10/11/12 firmware blobs for the AMDGPU kernel module |
| `kelp-base` | `/etc` overlay, `os-release`, `rc`, `services.toml`, `udhcpc.script`, `dev-perms.sh`, `/init`, and the `kelp-perf`/`kelp-zram`/`kelp-bench` helpers |
| `nano` | GNU nano editor (default editor; no vim), syntax highlighting |
| `ncurses` | `libncursesw` runtime and common terminfo entries |
| `fastfetch` | system information tool (minimal build with Kelp logo); included in the live image |

The live ISO installs `kelp-base`, `kernel`, `fastfetch`, `kelp-desktop`, `linux-firmware-iwlwifi` and `wpa_supplicant`. `kelp-desktop` pulls in Xorg 26.1, `xf86-input-evdev`, `xf86-video-fbdev`, `xinit`, IceWM 4.2.0 with the KelpAurora theme, underterm 1.8.0, DejaVu fonts, `xkeyboard-config`, `glxcheck`, `kelp-install-gui`, Mesa 26.3.3 (radeonsi/ACO plus softpipe fallback, X11 GLX/EGL/GBM, no libglvnd or Vulkan) and their runtime X11/Mesa dependency tree (zlib, glib, harfbuzz, openssl, X libraries, etc.); Wi-Fi adds the Intel firmware, supplicant and `libnl`. Header-only build packages (`xorgproto`, `xcb-proto`, `xtrans`) and opt-in packages are never installed into the live rootfs; `xorgproto` and `xtrans` are build-only and keep publishing their full staged headers for build-time consumers.

### Wi-Fi packages

Included in the single live ISO and copied to disk by `kelp-install`; not dependencies of `kelp-base`, so a hand-built base root stays lean:

| Package | What it gives you |
|---|---|
| `linux-firmware-iwlwifi` | Pinned Intel `iwlwifi` firmware blobs (51 `.ucode`/`.pnvm` files for legacy DVM through Wi-Fi 6/6E/7) installed flat in `/lib/firmware` |
| `wpa_supplicant` | WPA/WPA2/WPA3 (SAE) supplicant, `wpa_cli`, `wpa_passphrase`, and `/etc/wpa_supplicant/wpa_supplicant.conf.example` (pulls in `libnl`; `openssl` is already in the live image via Xorg) |

### Optional packages

Published in the repository, kept out of the base image so offline installs stay small:

| Package | What it gives you |
|---|---|
| `ca-certificates` | Mozilla root CA bundle (`/etc/ssl/certs/ca-certificates.crt`, `/etc/ssl/cert.pem`) |
| `flatpak` | opt-in Flatpak CLI/library and sandbox helpers (`bubblewrap`, `xdg-dbus-proxy`, `fuse3`, libostree/AppStream, gpgme); not in the live ISO or default session. See [docs/flatpak.md](docs/flatpak.md) |
| `dmenu` | opt-in X11 dynamic menu, `dmenu_path`/`dmenu_run`, `stest` and man pages; not in the live ISO or default session. See [docs/launchers.md](docs/launchers.md) |
| `rofi` | opt-in X11 application launcher/window switcher with `underterm` terminal support (`rofi-sensible-terminal`); pulls the XCB/XKB launcher libraries and `cairo>=1.18.6-1`. Not in the live ISO or default session. See [docs/launchers.md](docs/launchers.md) |
| `firefox` | source-built Firefox ESR 153.9.0esr (X11/GTK3, ALSA-only, no PulseAudio/PipeWire/Wayland/D-Bus session requirement); built and published by the separate Firefox workflow, opt-in via `dive add firefox` |
| `freedoom` | Freedoom Phase 1 and Phase 2 WAD data (for `doomgeneric`) |
| `doomgeneric` | Doom engine with a Linux VT/framebuffer backend; install `doomgeneric` + `freedoom` for the base console |

All package recipes (including the dependency stacks for Flatpak, dmenu/rofi, Firefox and Doom) are built and published by CI; `dive` pulls their dependencies automatically.

Install optional packages with `dive add flatpak` (or `firefox`, `dmenu`, `rofi`, etc.). There is no `vim`, `e2fsprogs`, `dosfstools`, `htop`, `tmux`, `python3`, `make`, `pkg-config`, `pciutils`, `usbutils`, `parted`, `iproute2`, `iwd`, `dhcpcd`, `openssh` or `git` by default: BusyBox already covers `vi`, `less`, `ip`, `mkfs.vfat`/`mke2fs`, `fdisk` and `wget`. The live desktop dependency closure includes `zlib`, `glib`, `harfbuzz` and `openssl` (via the X11/Mesa stack); the live image also installs `linux-firmware-iwlwifi`, `wpa_supplicant` and `libnl` for Intel Wi-Fi. `ca-certificates`, Flatpak, the launchers, Firefox and Doom are not installed by default.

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

`kelp-init` is PID 1. It mounts `/dev` (devtmpfs), `/dev/pts`, `/proc`, `/sys`, `/run`, `/tmp`, `/dev/shm` and cgroup2, pre-creates `/tmp/.X11-unix` (mode 1777, needed by non-root Xorg), sets the hostname from `/etc/hostname`, mounts `/etc/fstab` entries (resolving `PARTUUID=` through `/sys/class/block/*/uevent`, so the ESP lands at `/boot`), runs the one-shot `/etc/kelp/rc`, then supervises the services in `/etc/kelp/services.toml`:

```toml
[[service]]
name = "tty1"
exec = ["/sbin/getty", "-n", "-l", "/bin/sh", "38400", "tty1", "linux"]
```

The default service set is the tty1 shell, a serial getty only when `/dev/ttyS0` exists (`respawn = false`), the `kelp-netd` network manager, and the polling `/etc/kelp/dev-perms.sh` helper. Services are respawned on exit with exponential backoff for crash loops. `SIGUSR1` (`halt`) halts, `SIGUSR2`/`SIGINT` (`poweroff`, Ctrl-Alt-Del) power off, and `SIGTERM` (`reboot`) reboots; each signals service children and remaining processes, syncs and remounts `/` read-only first. If the config is missing, empty or invalid, PID 1 falls back to an emergency root shell on tty1. `kelp-init --check-config [PATH]` validates a file without booting.

### Kernel

Linux 6.18.71 LTS, generated by `config/kernel/gen-config.sh` from the upstream x86-64 defconfig with two patches in `config/kernel/patches/` (the CachyOS **BORE 7.0.4** burst-oriented scheduler, and the `CC_OPTIMIZE_FOR_PERFORMANCE_O3` kernel option that upstream lacks). The bzImage is zstd-compressed (`CONFIG_KERNEL_ZSTD`), about 1.5 MB smaller than gzip for this kernel and several times faster to decompress at boot; the host `zstd` tool is already required for the initramfs. Built at `-O3` with full preemption (`PREEMPT_DYNAMIC`, live ISO boots with `preempt=full`), `HZ=1000`, `performance` as the compiled-in default CPU governor (`schedutil` and `powersave` also built in for the `kelp-perf` profiles), and no stack protector, KASLR, CPU mitigations, CET/IBT, audit or security/LSM stack (boot entries pass `mitigations=off nokaslr nowatchdog`). Memory and I/O follow CachyOS defaults: transparent hugepages always plus read-only file THP, multigenerational LRU, CPU-partial SLUB, io_uring, FUSE passthrough/io_uring, and `mq-deadline` built in explicitly, plus runtime VM/scheduler tuning by `kelp-perf --boot` from `/etc/kelp/rc` and zram swap from `kelp-zram start`. Defconfig accounting/profiling leftovers (`SCHEDSTATS`, `TASKSTATS`, `BSD_PROCESS_ACCT`, `PROFILING`, `KEXEC`, `PSI`, `NETFILTER`, NFS/9p) are trimmed. Also includes `CONFIG_NTSYNC` (NT synchronization primitives for Wine/Proton), zram with the zstd backend compiled in, BBR + fq built in and selected as the network defaults, overlayfs, cgroup v2, namespaces, seccomp, EFI/VESA/fbdev console support, DRM fbdev emulation, simpledrm, virtio PCI/BLK/CONSOLE/NET, and the small QEMU bochs/virtio-gpu DRM drivers built in for VM modesetting. Common wired NIC drivers, USB HID/xHCI/EHCI/OHCI/UHCI, PS/2 keyboard/touchpad, AHCI, NVMe and USB storage are built in because there is no udev or automatic module loading; HDA/USB audio and the Intel Wi-Fi stack (`cfg80211`/`mac80211`, `iwlwifi`, `iwlmvm`, `iwlmld`, `iwldvm`) are modules, with amdgpu and audio probed in the background by BusyBox `modprobe` in `/etc/kelp/hw-probe.sh` (launched from `/etc/kelp/rc`) so slow firmware reads do not block the console or network. Intel Wi-Fi modules are probed there only when an Intel wireless PCI device is present and `/lib/firmware/iwlwifi-*.ucode` from `linux-firmware-iwlwifi` exists; the live ISO and its installed copy ship those blobs, so Intel Wi-Fi works out of the box while other machines skip the probe. No debug info, tracing or module signature payload. AMD GPUs are supported through `amdgpu` (built as a module and loaded once the root filesystem and Polaris firmware are available, waiting up to 15 s for an amdgpu-bound DRM card; `kelp-startx` waits briefly for it before choosing a DRM card) with AMD Display Core, Mesa/radeonsi (ACO) and software fallback; i915 and nouveau remain disabled. Userspace targets x86-64-v3; the kernel itself is generic x86-64 with `X86_NATIVE_CPU` explicitly disabled so early boot and EFI stubs never see AVX. Without udev, the supervised `/etc/kelp/dev-perms.sh` service keeps DRM, framebuffer, VT, evdev and ALSA nodes accessible, including GPUs or input devices that appear after boot.

### Layout

Traditional FHS, not merged-`/usr`: real `/bin`, `/sbin`, `/lib64`, `/usr/lib`. On x86-64 glibc puts the runtime shared objects and `ld-linux-x86-64.so.2` in `/lib64` and development files (`crt*.o`, `libc.so` scripts, headers) in `/usr/lib` and `/usr/include` in the build sysroot; `.prg` packages strip those development files at pack time and ship runtime files only.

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

[`.github/workflows/build.yml`](.github/workflows/build.yml) runs:

1. **test** — shell/Python syntax checks and `cargo test --workspace --locked` for `dive` (40 unit + 16 end-to-end CLI tests against a synthetic repository, including crash-recovery rollback), `kelp-init` (8 tests), `kelp-install` (16 tests: GPT, quoted/escaped config parsing, protected-disk guards, account shadow updates and login service config) and `kelp-net` (31 unit + 5 end-to-end daemon tests: sysfs classification, netlink parsing, DHCP helpers, wpa control protocol, CLI and daemon control socket, plus fake-sysfs/fake-tool hotplug, DHCP/USB-tethering, Wi-Fi supervision and one-command connect flows).
2. **toolchain** — restores the cached glibc toolchain, or builds it from source if the cache key changed; `toolchain.yml` keeps the cache warm on `main` when the toolchain or version files change.
3. **packages** — builds Rust binaries, the kernel and every recipe (with a `ccache` cache for C/C++ objects), then uploads `build/bin`, `build/repo` and the kernel image.
4. **iso** — builds the single live rootfs from the fresh repository with `dive` (`kelp-base`, `kernel`, `fastfetch`, `kelp-desktop`, `linux-firmware-iwlwifi`, `wpa_supplicant`), asserts the tools/theme/GUI, the 51-blob firmware set, supplicant binaries and kernel modules (`cfg80211`, `mac80211`, `iwlwifi`, `iwlmvm`, `iwlmld`, `iwldvm`) are present, and that dev-only and opt-in packages (including Flatpak, launchers, Firefox, Doom, `ca-certificates`) stay absent. It builds the initramfs and Limine ISO, then smoke boots it in QEMU with 512 MB RAM on both BIOS and UEFI. The smoke test checks `os-release`, kernel release, `dive`, installed packages, the performance profile (`kelp-perf status`), zram swap (`kelp-zram status`), tool/GUI availability, Intel Wi-Fi firmware/supplicant/modules and optional-package absence, automatic DHCP/DNS through `kelp-netd` on an emulated e1000 NIC, BORE, transparent hugepages, split-lock setting and relaxed device permissions. It then runs `scripts/install-test.py` (BIOS): installs to a sparse disk with root and user passwords, reboots the installed system, logs in over serial as root, and checks fstab PARTUUIDs, `/boot`/Limine, shadow hashes and permissions, accounts, `/etc/skel` KelpAurora/underterm defaults, post-install `kelp-perf`/`kelp-zram` state, tool/GUI presence, `kelp-netd`/`kelp-net`/`udhcpc.script` service wiring, absence of optional/dev packages, AMDGPU firmware/module, Wi-Fi firmware/supplicant/modules, Xorg/`kelp-startx`/`glxcheck` and `dive`. Finally `scripts/desktop-smoke.py` boots the desktop with 1024 MB RAM, starts `kelp-startx`, verifies Xorg/IceWM/KelpAurora/underterm, the new tools/GUI and a GLX context, and runs a non-root X11 smoke test; `scripts/flatpak-smoke.py` boots the live ISO, serves the fresh repository to the guest over QEMU user networking, installs the opt-in `flatpak` stack with `dive`, and runs the Flatpak/bubblewrap CLI and a real bwrap sandbox. Both are currently `continue-on-error` in the workflow so their logs are reported without blocking package publication.
5. On pushes to `main`, the binary repository is merged into the `pkg-repo` branch with `scripts/merge-repo.py`, preserving separately built packages such as Firefox.

The separate [`.github/workflows/firefox.yml`](.github/workflows/firefox.yml) workflow builds Firefox ESR from source and merges the resulting `.prg` into `pkg-repo`.

## Project pulse

<div align="center">
  <p>
    <a href="https://github.com/monoyuh/kelp/stargazers"><img src="https://img.shields.io/github/stars/monoyuh/kelp?style=for-the-badge&labelColor=0b201a&color=1f9d6b&logo=github" alt="GitHub stars"></a>
    <a href="https://github.com/monoyuh/kelp/forks"><img src="https://img.shields.io/github/forks/monoyuh/kelp?style=for-the-badge&labelColor=0b201a&color=1f9d6b" alt="GitHub forks"></a>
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
config/           pinned versions, source checksums, kernel config generator + patches
packages/         one directory per package: meta.env + build.sh (+ files/)
base/overlay/     files shipped by kelp-base (/etc, /root, udhcpc script)
dive/             Rust package manager
init/             Rust PID 1 + service supervisor
install/          Rust disk installer
scripts/          kernel/package/ISO builds, repo index/merge, QEMU smoke tests
.github/          CI workflows (Build, Toolchain cache, Firefox package)
docs/             architecture notes, packaging guide, desktop/Flatpak docs, assets
ROADMAP.md        what comes after the base system
```

## Docs

- [Architecture](docs/architecture.md) — build pipeline, init, installer, `dive` internals
- [Packaging](docs/packaging.md) — writing recipes, building `.prg` packages and mirroring `pkg-repo`
- [Kernel tuning](docs/kernel-tuning.md) — BORE/-O3 patches, config knobs and runtime sysctls
- [X11 desktop stack](docs/x11-stack.md) — X11 dependency order, underterm/IceWM, AMDGPU/Mesa notes
- [Firefox stack](docs/firefox-stack.md) — GTK3/NSS/ALSA layers and the Firefox ESR package workflow
- [Flatpak stack](docs/flatpak.md) — optional Flatpak, libostree, bubblewrap and runtime caveats
- [Intel Wi-Fi](docs/wifi.md) — firmware manifest, boot probing and manual `wpa_supplicant` setup (included in the live ISO)
- [Desktop launchers](docs/launchers.md) — optional dmenu and rofi packages and IceWM/underterm usage
- [Switching from Alpine](docs/from-alpine.md) — command map and design differences
- [Roadmap](ROADMAP.md) — from solid base to X11/IceWM desktop and Wine/Steam

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
