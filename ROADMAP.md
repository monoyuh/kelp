# Kelp Linux roadmap

Kelp 0.4.0 is the current release line: a from-scratch glibc base with a Rust
package manager, init and installer, a CI-built binary repository, and a
minimal X11/Kelp WM desktop. The roadmap below takes it from this base to a
daily-driver system that can replace an Alpine or Arch install for gaming and
general use.

## 0.3.x — solid base

- [x] glibc toolchain built from source in CI and cached (binutils 2.47, GCC
      16.2, glibc 2.44) with x86-64-v3 defaults, no PIE/SSP, `-O3` userland.
- [x] `dive`: add/del/upgrade/search/info/list/files/sync/clean, local +
      HTTP repositories, dependency resolution, no-hash installs for speed,
      manifest-based removal, `--root`/`--repo`/`--force`.
- [x] `kelp-init`: pseudo-fs mounts, hostname, one-shot rc, TOML
      services, respawn with backoff, orphan reaping, poweroff on signal.
- [x] Linux 6.18 LTS kernel package (BORE scheduler, PREEMPT_DYNAMIC,
      HZ=1000, THP always, MGLRU, io_uring, FUSE passthrough, ntsync,
      zram/zstd, EFI, virtio; wired NIC, USB/PS2 input and AHCI/NVMe/USB
      storage built in; HDA/USB audio and Wi-Fi as modules; `-O3`,
      mitigations and KASLR disabled, CachyOS-style runtime VM/scheduler
      tuning).
- [x] Base packages: glibc, gcc-runtime, busybox, limine, dive,
      kelp-init, kelp-install, kernel, kelp-base.
- [x] Live ISO (Limine hybrid BIOS/UEFI, zstd cpio initramfs) + QEMU smoke
      test at 512 MB RAM.
- [x] `pkg-repo` branch published on every main build.
- [x] Speed-first defaults: `-O3` kernel and userland, CPU mitigations,
      KASLR, stack protector, audit/LSM and hardening checks disabled, boot
      entries pass `mitigations=off nokaslr nowatchdog`; `dive` skips
      download and per-file SHA-256 verification. Signed indexes and
      hardening layers are intentionally not planned.
- [x] Crash-safe transaction journal: `dive add`/`upgrade`/`del` back up every
      touched file, manifest and history offset first; an error rolls back
      immediately and an interrupted transaction is rolled back automatically
      by the next `dive` invocation.
- [x] Package file-conflict detection: `dive add` refuses to overwrite a path
      owned by another installed package (or another package in the same
      transaction) before touching the root; `--force` overrides.
- [x] Real version comparison (`1.2.3` vs `1.10`, `~rc1 < release`, epochs)
      and version constraints in dependencies (`>=`, `<=`, `=`, `>`, `<`);
      `upgrade` never downgrades an installed package.
- [x] `dive verify`: checks that installed files listed in manifests still
      exist (fast existence check only; content hashing is deliberately
      skipped).
- [x] `dive history`: transaction log of installs/upgrades/removals
      (`/var/lib/dive/history.jsonl`).

## 0.4 — installable system

- [x] `kelp-install` (Rust, experimental): GPT (ESP + 1 MiB BIOS boot +
      ext2 root), mkfs with BusyBox, copy the live rootfs, Limine UEFI
      (`BOOTX64.EFI`) + BIOS (`limine bios-install`), fstab/hostname, direct
      `root=PARTUUID` boot without initramfs.
- [x] Installed system mounts `/boot` (the ESP) from `/etc/fstab`; `kelp-init`
      resolves `PARTUUID=` through `/sys/class/block/*/uevent` without udev.
- [x] Root password and admin user creation at install (`--root-password`,
      `--user`, `--user-password`): SHA-512 crypt in `/etc/shadow` mode 0600,
      `/etc/securetty`, `/etc/skel`, and getty switched to `/bin/login`.
- [x] `--config FILE` scripted installer mode (`key=value`, CLI overrides).
- [x] zram swap at boot (zstd, 50% RAM capped at 4 GiB, `/etc/kelp/zram.conf`).
- [ ] Installer follow-ups: resize/grow root. (NIC drivers are built in;
      `/etc/kelp/hw-probe.sh` loads Wi-Fi/audio/amdgpu modules on installed
      boot when the hardware and firmware are present; the Intel Wi-Fi
      firmware and supplicant are copied from the live image.) Disk
      encryption is not planned: Kelp trades security for speed.
- [x] CI install test (`scripts/install-test.py`): install to a sparse disk in
      QEMU from the live ISO, reboot, log in over serial and run `dive`.
- [x] Persistent `pkg-repo` snapshots and release ISOs attached to GitHub
      releases (tags `v*`; v0.3.0 published, v0.4.0 release in progress).
- [x] Graphical installer front end (`kelp-install-gui`, Xlib/Xft only) that
      writes a temporary mode-0600 config and runs `kelp-install`; the serial
      `kelp-install` CLI remains canonical. Installer guards refuse `/dev/sdb`
      and `/dev/sdc` and round-trip quoted/escaped passwords safely.
- [x] Performance scripts in the base image: `kelp-perf` profiles
      (`performance`, `balanced`, `powersave`), `kelp-zram` (start/stop/
      status/resize) and `kelp-bench`; `/etc/kelp/perf.conf` defaults to
      `performance` and `/etc/kelp/rc` invokes both helpers at boot.
- [x] KelpAurora Kelp WM rice: flat deep-emerald theme with no wallpaper/image
      dependency, lean taskbar with monitor applets off, Kelp menu and key
      bindings.
- [x] Live ISO closure trimmed: header-only `xorgproto`/`xcb-proto`/`xtrans`
      and opt-in packages (Flatpak, launchers, Firefox, Doom, CA
      certificates) stay out of the live rootfs and are asserted against in
      CI. Intel Wi-Fi firmware (`linux-firmware-iwlwifi`), `wpa_supplicant`
      and the modular `iwlwifi` stack are part of the single live ISO, so
      supported wireless hardware works without a separate image.
      Optional audio-stack (PulseAudio/PipeWire/WirePlumber/pavucontrol)
      and tools (btop/afetch/hyfetch/cava/VSCodium) packages are likewise
      published but not installed in the live image.
- [ ] Self-hosted Rust toolchain: build rustc/cargo with our toolchain so
      Rust binaries no longer depend on the runner's glibc (currently built
      with Ubuntu's rustc against glibc 2.39 and run against 2.44, which is
      forward-compatible).
- [x] Network manager: zero-dependency Rust `kelp-netd` + `kelp-net` CLI.
      Netlink hotplug watch (3 s fallback tick), DHCP via BusyBox `udhcpc`
      with route metrics (wired 100, USB tethering 200, wireless 300),
      per-interface DNS and atomic `/etc/resolv.conf` rebuilds, disconnect
      cleanup, and `wpa_supplicant` supervision plus `/run/kelp-net.sock`
      control API for scanning/connecting/forgetting.
- [~] Wi-Fi: Intel firmware (`linux-firmware-iwlwifi`) and `wpa_supplicant`
      (with `libnl`) ship in the single live ISO and installed copy;
      `/etc/kelp/hw-probe.sh` loads the iwlwifi modules only when Intel
      wireless hardware and the firmware blobs are present. `kelp-netd`
      drives `wpa_supplicant` and `kelp-net wifi ...` manages saved networks.
      Still open: non-Intel firmware/drivers and Wi-Fi 8/SC2 coverage beyond
      Linux 6.18.71. We do not ship `iwd` or `dhcpcd`.

## 0.5 — usable general-purpose userspace

- [ ] Essential package set only (plus the dependencies they need):
      `ca-certificates`, `libnl`, `openssl`, `wpa_supplicant` (wireless,
      included in the live image), `ncurses`, and `nano` (default editor,
      pulled in by `kelp-base`), then `kmod` to load audio modules on
      installed boot, and `curl` for HTTPS downloads with real certificate
      validation.
      No `vim`, `e2fsprogs`, `dosfstools`, `htop`, `tmux`, `less`,
      `python3`, `make`, `pkg-config`, `pciutils`, `usbutils`, `parted`,
      `iproute2`, `iwd`, `dhcpcd`, `openssh` or `git` by default: BusyBox
      already covers `vi`, `less`, `ip`, `mkfs.vfat`/`mke2fs`, `fdisk` and
      `wget`, and anything else is optional user-installed software. The live
      desktop dependency closure does pull in `zlib`, `glib`, `harfbuzz` and
      `openssl`; base-only roots stay smaller.
- [ ] Multi-user bits: `shadow` (passwd/useradd/chage), PAM optional, proper
      `/etc/skel`, default user creation at install.
- [ ] Repository tooling: `dive repo-add` helper for local builds, delta or
      cache proxy (`dive` already caches archives by index key).
- [x] Documentation for packaging a new `.prg` and for mirroring `pkg-repo`
      (`docs/packaging.md`).

## 0.6 — graphics, X11 and Kelp WM (no KDE)

Decision: the shipped desktop is **Kelp WM** (a stripped, pure-X11 fork of
IceWM 4.2.0) on X11 — lightweight, familiar and far below the RAM budget,
with no compositor, no animation system or animation stub (minimize and
restore are direct iconify/map operations, not animations), no Xft or
Wayland requirement. No KDE/Qt desktop stack.

- [x] AMDGPU kernel module + Polaris firmware package, loaded by
      `/etc/kelp/rc`; Mesa 26.3.3 with radeonsi/ACO plus softpipe fallback
      and X11 GLX/EGL/GBM (no libglvnd, no Vulkan yet). Intel `i915` and
      NVIDIA `nouveau` remain disabled.
- [x] X11 stack from source: `xorgproto`, `libXau`/`libXdmcp`/`libxcb`,
      `libX11`/`libXext`/`libXft`/`libXrender`/`libXpm`, `xkeyboard-config`,
      `xkbcomp`, `xorg-server` (modesetting + evdev + fbdev drivers),
      `libevdev`, `fontconfig` + DejaVu fonts, `xinit`/`startx` helper.
- [x] **Kelp WM** as the default session (stripped IceWM 4.2.0 fork with
      cached title pixmaps, batched X events, priority boost, built-in
      `startup`, default theme/menu and `/etc/skel/.icewm` prefs), **underterm** as the default terminal
      (`underterm-x11` v1.8.0, CPU-drawn, true colour, ligatures, kitty
      graphics and scrollback), and `kelp-desktop` in `ALL_PACKAGES` and the
      live ISO.
- [x] Session entry point `kelp-startx` with per-session evdev input
      configuration, DRM card selection/fallback to fbdev, and default
      Kelp WM/underterm setup; bare `startx` skips the generated input config.
- [x] Opt-in `dmenu` and `rofi` launchers (with xcb-util, libxkbcommon and
      startup-notification) built and published, outside the default session.
- [x] ALSA-only userspace (`alsa-lib`) and HDA/USB audio modules probed by
      `/etc/kelp/rc`; no PulseAudio/PipeWire in the base image.
- [x] Opt-in audio stack (`pulseaudio`, `pipewire`, `wireplumber`,
      `pavucontrol`) and tools (`btop`, `afetch`, `hyfetch`, `cava`,
      `vscodium`) built and published, outside the default image.
- [ ] Remaining desktop polish: Intel/NVIDIA GPU drivers, hardware video
      acceleration (VA-API), Vulkan/RADV, a dynamic `.desktop` menu wired to
      installed entries, clipboard/screenshot tools, optional `keyd`/`kmonad`,
      and a measured idle-RAM/performance pass on real hardware.

## 0.7 — gaming and compatibility (why glibc)

- [ ] 32-bit runtime: glibc i686 multilib (`lib32-*` packages, `/usr/lib32`)
      built with a second toolchain pass, plus 32-bit Vulkan/Mesa and
      `libgcc`/`libstdc++`. Needed for Steam and many Wine prefixes.
- [ ] Wine / Proton packages (`wine`, `proton-ge`/`proton-cachyos` as
      source recipes or clearly-pinned binary repacks), `winetricks`,
      `vulkan-loader`, Vulkan ICDs (RADV/ANV/NVK), `mesa` 32-bit.
- [ ] Kernel: enable `ntsync` (already on), futex2/winesync, `fsync` patches
      optional; `CONFIG_HZ=1000` + `preempt=full` validated for latency.
- [ ] `osu!stable` and Steam smoke checklist in CI docs (manual runs on real
      hardware; QEMU can at least verify Wine starts and creates a prefix).
- [ ] Audio low-latency tuning (PipeWire quantum profile; PipeWire is now
      packaged opt-in), `gamemode` optional (can be a Rust reimplementation).
- [ ] `bubblewrap`-free operation is the default; Flatpak optional as a
      user-space extra, never required.

## 1.0 — daily driver

- [ ] Full installer with rollback-friendly packaging and performance-focused
      defaults.
- [ ] Automated hardware test matrix (QEMU + at least one Haswell-era and one
      modern physical machine) with every release.
- [ ] Stable repository contract: `index.json` format 1 frozen, package ABI
      policy documented, fast unsigned update process (security hardening is
      explicitly traded for speed).
- [ ] Docs for switching from Alpine/Arch: command mapping, philosophy,
      differences (glibc, non-merged `/usr`, `dive`, `kelp-init`).
