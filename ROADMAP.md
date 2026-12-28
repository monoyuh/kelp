# Peregrine Linux roadmap

Peregrine 0.3.0 is the reboot: a from-scratch base system with a Rust package
manager, Rust init, glibc-only userland and a CI-built binary repository. The
roadmap below takes it from a bootable live shell to a daily-driver desktop
that can replace an Alpine or Arch install for gaming and general use.

## 0.3.x — solid base (current)

- [x] glibc toolchain built from source in CI and cached (binutils 2.47, GCC
      16.2, glibc 2.44) with x86-64-v3 defaults, PIE and SSP.
- [x] `dive`: add/del/upgrade/search/info/list/files/sync/clean, local +
      HTTP repositories, dependency resolution, SHA-256 verification before
      unpacking, manifest-based removal, `--root`/`--repo`/`--force`.
- [x] `peregrine-init`: pseudo-fs mounts, hostname, one-shot rc, TOML
      services, respawn with backoff, orphan reaping, poweroff on signal.
- [x] Linux 6.18 LTS kernel package (PREEMPT_DYNAMIC, HZ=1000, ntsync,
      zram/zstd, EFI, virtio, common drivers as modules).
- [x] Base packages: glibc, gcc-runtime, busybox, limine, dive,
      peregrine-init, peregrine-install, kernel, peregrine-base.
- [x] Live ISO (Limine hybrid BIOS/UEFI, zstd cpio initramfs) + QEMU smoke
      test at 512 MB RAM.
- [x] `pkg-repo` branch published on every main build.
- [ ] Signed repository metadata (Ed25519: index signed with a project key,
      `dive` verifies; SHA-256 stays as the content check).
- [ ] Transaction journal so an interrupted `dive add`/`del` can be completed
      or rolled back.
- [x] Package file-conflict detection: `dive add` refuses to overwrite a path
      owned by another installed package (or another package in the same
      transaction) before touching the root; `--force` overrides.
- [x] Real version comparison (`1.2.3` vs `1.10`, `~rc1 < release`, epochs)
      and version constraints in dependencies (`>=`, `<=`, `=`, `>`, `<`);
      `upgrade` never downgrades an installed package.
- [x] `dive verify`: installed files checked against SHA-256 recorded in
      manifests at install time (reports missing/modified files, non-zero exit).
- [x] `dive history`: transaction log of installs/upgrades/removals
      (`/var/lib/dive/history.jsonl`).

## 0.4 — installable system

- [x] `peregrine-install` (Rust, experimental): GPT (ESP + 1 MiB BIOS boot +
      ext2 root), mkfs with BusyBox, copy the live rootfs, Limine UEFI
      (`BOOTX64.EFI`) + BIOS (`limine bios-install`), fstab/hostname, direct
      `root=PARTUUID` boot without initramfs.
- [x] Installed system mounts `/boot` (the ESP) from `/etc/fstab`; `peregrine-init`
      resolves `PARTUUID=` through `/sys/class/block/*/uevent` without udev.
- [ ] Installer follow-ups: root password / admin user creation, optional
      zram swap, `--config` scripted mode for CI, module loading (`modprobe`)
      for NIC/GPU modules on installed boot.
- [ ] CI install test: install to a qcow2 in QEMU from the live ISO, reboot
      from the disk, reach a shell and run `dive`.
- [ ] Persistent `pkg-repo` snapshots and release ISOs attached to GitHub
      releases (tags `v*`).
- [ ] Self-hosted Rust toolchain: build rustc/cargo with our toolchain so
      Rust binaries no longer depend on the runner's glibc (currently built
      with Ubuntu's rustc against glibc 2.39 and run against 2.44, which is
      forward-compatible).
- [ ] Networking service definitions: DHCP client (`udhcpc`), `iwd`/`wpa_supplicant`
      option, `/etc/resolv.conf` handling; keep them opt-in so the default
      boot stays tiny.

## 0.5 — usable general-purpose userspace

- [ ] Package set beyond the base: `ca-certificates`, `openssh`, `git`,
      `curl`, `nano`/`vim`, `less`, `tmux`, `python3`, `make`, `pkg-config`,
      `pciutils`, `usbutils`, `htop`, `e2fsprogs`, `dosfstools`, `parted`,
      `kmod`, `iproute2`, `iwd`, `dhcpcd`. Each as a recipe; prefer small
      upstreams, build in CI matrix/jobs.
- [ ] Multi-user bits: `shadow` (passwd/useradd/chage), PAM optional, proper
      `/etc/skel`, default user creation at install.
- [ ] Repository tooling: `dive repo-add` helper for local builds, delta or
      cache proxy (`dive` already caches by SHA-256).
- [ ] Documentation for packaging a new `.prg` and for mirroring `pkg-repo`.

## 0.6 — graphics and audio

- [ ] Mesa + DRM drivers (i915, amdgpu, nouveau) as packages; firmware blobs
      (`linux-firmware` split by vendor, or on-demand) clearly separated from
      the free base.
- [ ] Wayland stack: a wlroots-based or Rust compositor (candidates: niri,
      river, smithay-based session), `foot` or `alacritty` terminal,
      `pipewire` + `wireplumber` for audio, `seatd`/`elogind` alternative for
      session/seat handling, `fontconfig` + DejaVu/Iosevka fonts.
- [ ] Display manager optional — default session starts from the tty via a
      small Rust launcher rather than a heavy DM.
- [ ] Input: libinput, xkbcommon, keyd or kmonad optional.
- [ ] Performance pass against the RAM/storage budget: idle target around
      200 MB with a compositor, session/daemon model documented, zram swap
      enabled by default on low-RAM machines.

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

- [ ] Full installer with encryption (LUKS) and rollback-friendly packaging.
- [ ] Automated hardware test matrix (QEMU + at least one Haswell-era and one
      modern physical machine) with every release.
- [ ] Stable repository contract: `index.json` format 1 frozen, package ABI
      policy documented, security update process with signed indexes.
- [ ] Docs for switching from Alpine/Arch: command mapping, philosophy,
      differences (glibc, non-merged `/usr`, `dive`, `peregrine-init`).
