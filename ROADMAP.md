# Kelp Linux roadmap

Kelp 0.3.0 is the reboot: a from-scratch base system with a Rust package
manager, Rust init, glibc-only userland and a CI-built binary repository. The
roadmap below takes it from a bootable live shell to a daily-driver desktop
that can replace an Alpine or Arch install for gaming and general use.

## 0.3.x — solid base (current)

- [x] glibc toolchain built from source in CI and cached (binutils 2.47, GCC
      16.2, glibc 2.44) with x86-64-v3 defaults, no PIE/SSP, `-O3` userland.
- [x] `dive`: add/del/upgrade/search/info/list/files/sync/clean, local +
      HTTP repositories, dependency resolution, no-hash installs for speed,
      manifest-based removal, `--root`/`--repo`/`--force`.
- [x] `kelp-init`: pseudo-fs mounts, hostname, one-shot rc, TOML
      services, respawn with backoff, orphan reaping, poweroff on signal.
- [x] Linux 6.18 LTS kernel package (BORE scheduler, PREEMPT_DYNAMIC,
      HZ=1000, THP always, MGLRU, io_uring, FUSE passthrough, ntsync,
      zram/zstd, EFI, virtio, common drivers as modules, `-O3`, mitigations
      and KASLR disabled, CachyOS-style runtime VM/scheduler tuning).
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
- [ ] Installer follow-ups: module loading (`modprobe`) checks for NIC/audio
      modules on installed boot, resize/grow root. Disk encryption is not
      planned: Kelp trades security for speed.
- [x] CI install test (`scripts/install-test.py`): install to a sparse disk in
      QEMU from the live ISO, reboot, log in over serial and run `dive`.
- [x] Persistent `pkg-repo` snapshots and release ISOs attached to GitHub
      releases (tags `v*`; v0.3.0 published).
- [ ] Self-hosted Rust toolchain: build rustc/cargo with our toolchain so
      Rust binaries no longer depend on the runner's glibc (currently built
      with Ubuntu's rustc against glibc 2.39 and run against 2.44, which is
      forward-compatible).
- [x] Wired networking: `/etc/kelp/net.sh` service runs `udhcpc` on
      physical Ethernet NICs, handles `/etc/resolv.conf` and retries leases.
- [ ] Wireless networking: `wpa_supplicant` (recipe in `0.5`) plus Wi-Fi
      firmware and a small configuration tool; keep it opt-in so wired/offline
      boot stays tiny. We do not ship `iwd` or `dhcpcd`.

## 0.5 — usable general-purpose userspace

- [ ] Essential package set only (plus the dependencies they need):
      `ca-certificates`, `libnl`, `openssl`, `wpa_supplicant` (wireless,
      opt-in), `ncurses`, and `nano` (default editor, pulled in by
      `kelp-base`), then `kmod` to load Wi-Fi/audio modules on installed
      boot, and `curl` for HTTPS downloads with real certificate validation.
      No `vim`, `zlib`, `e2fsprogs`, `dosfstools`, `htop`, `tmux`, `less`,
      `python3`, `make`, `pkg-config`, `pciutils`, `usbutils`, `parted`,
      `iproute2`, `iwd`, `dhcpcd`, `openssh` or `git` by default: BusyBox
      already covers `vi`, `less`, `ip`, `mkfs.vfat`/`mke2fs`, `fdisk` and
      `wget`, and anything else is optional user-installed software.
- [ ] Multi-user bits: `shadow` (passwd/useradd/chage), PAM optional, proper
      `/etc/skel`, default user creation at install.
- [ ] Repository tooling: `dive repo-add` helper for local builds, delta or
      cache proxy (`dive` already caches archives by index key).
- [x] Documentation for packaging a new `.prg` and for mirroring `pkg-repo`
      (`docs/packaging.md`).

## 0.6 — graphics, X11 and IceWM (no KDE)

Decision: the shipped desktop is **IceWM** on X11 — lightweight, familiar
and far below the RAM budget. No KDE/Qt desktop stack, no Wayland requirement.

- [ ] Mesa + DRM drivers (i915, amdgpu, nouveau) as packages; firmware blobs
      (`linux-firmware` split by vendor, or on-demand) clearly separated from
      the free base. Re-enable the kernel GPU drivers now that X11/Mesa are
      coming.
- [ ] X11 stack from source: `xorgproto`, `libXau`/`libXdmcp`/`libxcb`,
      `libX11`/`libXext`/`libXft`/`libXrender`/`libXpm`, `xkbcommon`/`xkbdata`,
      `xkbcomp`, `xorg-server` (modesetting + evdev + kbd drivers),
      `libinput`/`libevdev`, `fontconfig` + DejaVu/Iosevka fonts,
      `xinit`/`startx` helper.
- [ ] **IceWM** package as the default session (plus a small default theme,
      menu and `~/.icewm` prefs), **underterm** (`underterm-x11`, pin v1.8.0)
      as the default terminal — MIT, CPU-drawn with no GPU requirement,
      ~5–6 MB PSS idle, true colour, ligatures, kitty graphics and 100k
      scrollback — packaged with the X11 stack once `pixman`, `freetype`,
      `harfbuzz`, `imlib2`, `libpng` and `libxkbcommon` are in the repo;
      `st`/`xterm` only as a fallback. Plus `xterm`-compatible clipboard
      tooling and a minimal X11 screenshot tool as needed. Recipe is staged
      in `packages/underterm/` (pinned v1.8.0, X11 build, `underterm`
      symlink and terminfo) and stays out of `ALL_PACKAGES` until the X11
      dependency recipes exist.
- [ ] Icon/theme basics and a menu wired to installed `.desktop` entries;
      no display manager required — start the session from the tty with
      `kelp-startx` via a small Rust launcher, with raw `xinit`/`startx`
      remaining the fallback for manual configs.
- [ ] Audio: ALSA userspace (`alsa-lib` + `alsa-utils`) first, then
      `pipewire` + `wireplumber` optional; HDA/USB audio modules loaded via
      modprobe on installed boot.
- [ ] Input: libinput, xkbcommon, keyd or kmonad optional.
- [ ] Performance pass against the RAM/storage budget: idle target around
      200 MB with IceWM, session/daemon model documented, zram swap enabled by
      default on low-RAM machines.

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
- [ ] Audio low-latency tuning (PipeWire quantum profile), `gamemode`
      optional (can be a Rust reimplementation).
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
