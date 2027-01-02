# Architecture notes

## Build flow

```
config/versions.env (versions and Git commits) + config/sources.sha256 (archive hashes)
        │
        ▼
toolchain/build.sh ──► build/toolchain (binutils, GCC 16 C/C++, glibc 2.44 sysroot)
        │
        ▼
scripts/build-packages.sh
  ├─ cargo build --release (dive, kelp-init, kelp-install, kelp-net) [Rust, -C target-cpu=x86-64-v3]
  ├─ scripts/build-kernel.sh                         [Linux 6.18 LTS, cross-built; kelp-genconfig]
  └─ packages/<name>/build.sh + pack-package.sh      [.prg + .entries/<name>.json]
        │
        ▼
scripts/make-index.py ──► build/repo/{index.json, x86_64/*.prg}
        │
        ▼
scripts/build-iso.sh
  ├─ build/bin/dive --root build/iso-root --repo build/repo add \
  │     kelp-base kernel fastfetch kelp-desktop linux-firmware-iwlwifi linux-firmware-rtw88 wpa_supplicant
  ├─ cpio + zstd ──► build/iso/boot/initramfs-linux.img
  └─ Limine + xorriso ──► kelp-<ver>-x86_64.iso
        │
        ▼
scripts/smoke-test.py (QEMU, 512 MB)
```

## Toolchain

`toolchain/build.sh` is LFS-style and self-contained:

1. binutils 2.47 (deterministic archives, no gold/gdb/sim)
2. Linux 6.18.71 headers installed into the sysroot
3. GCC 16.2.0 stage 1: C only, `--without-headers --with-newlib`,
   `all-gcc` + `all-target-libgcc`
4. glibc 2.44: `CFLAGS=-O3 -pipe`, `--prefix=/usr --libdir=/usr/lib
   --enable-kernel=5.10 --disable-nscd`, installed with `DESTDIR=$SYSROOT`.
   The stage-1 toolchain has no C++ frontend, so glibc is configured with
   `CXX=false`; otherwise autoconf picks up the host `g++` for its test
   support programs. On x86-64 glibc's own target fragment sets
   `slibdir=rtlddir=/lib64`, so runtime shared objects and
   `ld-linux-x86-64.so.2` land in `/lib64` while development files land in
   `/usr/lib`. (If a build ever installs the loader in `/usr/lib`, the script
   adds a relative `/lib64` symlink.)
5. GCC 16.2.0 stage 2: C and C++ (`libstdc++`), `--with-arch=x86-64-v3
   --with-tune=generic --disable-multilib --disable-libsanitizer`. The
   compiler is built without PIE or stack-protector defaults: Kelp chooses
   speed over hardening. Package recipes source `scripts/lib.sh`, which
   exports `-O3 -pipe` and `-Wl,-O1,--as-needed` for userland builds. Because the sysroot sits
   inside `--prefix`, configure defines `TARGET_SYSTEM_ROOT_RELOCATABLE`;
   the build strips that define from the generated `gcc/Makefile` so the
   compiler in the build tree uses the absolute sysroot instead of
   relocating it into the target-library build directory (which broke
   `stdio.h` lookup while building `libgcc`).
6. Validation runs a dynamic and a static test binary through the freshly
   built loader.

The toolchain directory is cached by `actions/cache` under a key derived
from `toolchain/build.sh`, `config/versions.env` and
`config/sources.sha256`. Because the cache is created on `main`, pull-request
workflows can restore it.

C/C++ package builds also use `ccache` when it is installed (CI does this,
restoring `build/cache/ccache`). `scripts/lib.sh` creates symlinks named
`x86_64-linux-gnu-gcc`/`g++` pointing at the `ccache` binary and prepends
that directory to `PATH`, so autoconf, kbuild, OpenSSL and every recipe call
`ccache` transparently without recipe changes. Rust builds are not covered
by `ccache`.

## Rust components

`dive`, `kelp-init`, `kelp-install`, `kelp-net` and `kelp-genconfig` are
workspace members built with the runner's stable Rust toolchain (`--locked`,
LTO, `panic=abort`, stripped). They link dynamically against glibc like
everything else; the runner's glibc (2.39 on Ubuntu 24.04) is older than the
distribution's (2.44), so the binaries run unchanged. Rust's `std` needs
`libgcc_s.so.1`, which `gcc-runtime` provides. `kelp-genconfig` is a
build-time host helper for `scripts/build-kernel.sh`; the other four are
shipped system binaries.

- `dive` has no async runtime: plain blocking `ureq` + rustls for HTTP(S),
  `tar` + `zstd` for extraction, `serde_json` for indexes/manifests.
  `sha2` only derives the short index-cache key; downloads and installed
  files are not hashed (speed over integrity).
- `kelp-init` has three dependencies: `libc`, `serde`, `toml`. The main
  loop is a 100 ms poll over direct children plus a `waitpid(-1, WNOHANG)`
  orphan reaper; statuses collected by the reaper are handed back to the
  owning service so respawn/backoff logic stays uniform.
- `kelp-genconfig` has no dependencies. It runs `make ARCH=x86_64 defconfig`,
  applies Kelp's kernel settings directly to `.config` in Rust, then runs
  `make ARCH=x86_64 olddefconfig` and copies the result to the requested
  output (skipping the copy when it is already the same file). Its option
  list is the single source of truth for kernel tuning; CI tests both the
  `.config` editor and the CLI against a fake kernel tree.

## Package format

`.prg` = zstd(level 19) of a GNU tar archive with entries relative to `/`
(`./usr/bin/foo`), `--sort=name --mtime=@0 --owner=0 --group=0
--numeric-owner`. The index entry carries name, version, description,
license, depends, installed size, archive size, SHA-256 and relative path.

Packages ship runtime files only: `scripts/build-packages.sh` packs a
filtered copy of each staged tree (`build/work/pack/<pkg>`) with headers,
static libraries, libtool archives, pkg-config/CMake/aclocal metadata,
GIR/Vala files and `/usr/lib` startup/object files removed. The full stage in
`build/work/stage/<pkg>` is left untouched for later recipes. Header-only
packages left with no runtime files (such as `xorgproto` and `xtrans`) are
packed from the full build stage instead, keeping them available to
`stage-repo.sh` consumers like the Firefox workflow. Installed size in the
index reflects whichever tree was packed.

Extraction rules in `dive`:

- only regular files, directories, symlinks and hardlinks are extracted;
- absolute paths, `..` components and `Prefix` components are rejected with
  an error ("unsafe archive path") before anything is written;
- existing files/symlinks are replaced atomically enough for package
  upgrades (remove then create); replacing a directory with a file is an
  error;
- dependency entries may carry version constraints (`foo>=1.2`, `foo=1.0`,
  `foo<2`); resolution refuses a repository version that does not satisfy a
  constraint and `upgrade` only moves forward (newer wins, no downgrades);
- all archives of a transaction are fetched before the first file is
  unpacked, with no SHA-256 verification on fetch (speed over integrity);
- `add`, `upgrade` and `del` are journaled transactions: touched files,
  package manifests and the history offset are backed up under
  `/var/lib/dive/txn/` before mutations begin, and the journal is published
  atomically. A normal error rolls the transaction back immediately; after a
  crash or power loss the next `dive` invocation restores the backups and
  truncates the history before running any command;
- installation state is one JSON manifest per package under
  `/var/lib/dive/installed/` with its file list (no per-file hashes).
  `dive verify` only checks that listed files still exist; removal deletes
  only files not owned by another installed package and prunes empty parent
  directories.

## Root filesystem and boot

The live ISO's initramfs **is** the root filesystem: a zstd cpio archive of
the tree `dive` installed from `build/repo`. With `CONFIG_TMPFS` enabled and
no `root=` parameter, the kernel unpacks it into a tmpfs rootfs (capped by
`initramfs_options=size=75%` in `limine.conf`; the kernel default is 50% of
RAM, which is too small for the desktop stack on a 512 MB machine) and runs
`/init` (a symlink to `sbin/init`). `kelp-init`
then mounts devtmpfs, devpts, proc, sysfs, tmpfs on `/run`, `/tmp`,
`/dev/shm` and cgroup2, sets the hostname, runs `/etc/kelp/rc`, and
starts the services in `/etc/kelp/services.toml`. There is no
initramfs-tools, no udev and no shell-based early boot; live memory use is
dominated by the rootfs tmpfs itself.

`build-iso.sh` layers the kernel image, initramfs, `limine-bios.sys` and
`limine.conf` on top, adds Limine's El Torito/EFI boot images through
`xorriso -as mkisofs`, and runs `limine bios-install` for the hybrid MBR.
Boot entries pass `rdinit=/sbin/init initramfs_options=size=75%
console=tty0 console=ttyS0,115200 preempt=full mitigations=off nokaslr
nowatchdog` so serial consoles and
virtual machines see the whole boot and the kernel runs without exploit
mitigations, KASLR or watchdog overhead.
The cpio includes `/boot/vmlinuz-linux` so the live system can install its
kernel onto a target disk. USB HID/xHCI/EHCI, PS/2 keyboard, AHCI, NVMe and
common wired NIC drivers are built into the kernel (not modules) because
there is no udev or automatic module loading; `/etc/kelp/rc` launches
`/etc/kelp/hw-probe.sh` in the background, which uses BusyBox `modprobe` for
`amdgpu` and HDA/USB audio without blocking console or network startup. The
same probe loads the modular Intel and RTL8822BU USB Wi-Fi stacks when the
matching firmware blobs are present. The firmware packages and
`wpa_supplicant` ship in the single live rootfs built by `build-iso.sh` at
`build/iso-root`, and `kelp-install` copies them to the installed system.
`services.toml` starts the
serial getty only when `/dev/ttyS0` exists so machines without a serial port
do not respawn a failing getty. The same `services.toml` starts
`/usr/bin/kelp-netd`, the zero-dependency Rust network manager. It watches
`RTMGRP_LINK` netlink events with a 3 s fallback tick, brings every
non-loopback NIC up, classifies wired, USB-tethering and wireless interfaces
from sysfs, and runs BusyBox `udhcpc` with `IF_METRIC` 100/200/300 through
`/etc/kelp/udhcpc.script`. The hook installs the lease and metric-prioritized
default route, keeps per-interface DNS state in
`/run/kelp-net/resolv.<iface>` and rebuilds `/etc/resolv.conf` atomically; on
carrier loss or unplug the daemon stops `udhcpc` and flushes the address.
When `wpa_supplicant` is installed (it ships in the live image and installed copy, though not as a dependency of `kelp-base`), `kelp-netd` supervises it
with `-C /run/wpa_supplicant`, creates `/etc/wpa_supplicant/wpa_supplicant.conf`
on demand and serves `STATUS`, `SCAN`, `CONNECT`, `DISCONNECT` and `FORGET`
on `/run/kelp-net.sock` for the `kelp-net` CLI. Before services start, the one-shot `/etc/kelp/rc`
brings up loopback and enables zram swap (zstd, sized as a percentage of
`MemTotal` with a cap via `/etc/kelp/zram.conf`).

## Disk installer

`kelp-install` (Rust, shipped in the live rootfs) writes a GPT with three
partitions: a FAT32 EFI System Partition mounted at `/boot`, a 1 MiB BIOS boot
partition for Limine, and an ext2 root partition occupying the rest of the
disk. It formats them with BusyBox (`mkfs.vfat`, `mke2fs`), mounts them under
a temporary directory, copies the live root filesystem (excluding pseudo
filesystems), writes `/etc/fstab` and `/etc/hostname`, and places
`EFI/BOOT/BOOTX64.EFI`, `vmlinuz-linux`, `limine-bios.sys` and `limine.conf`
on the ESP. After unmounting it runs `limine bios-install` to write the BIOS
stage 1/2 into the BIOS boot partition.

The installed system boots without an initramfs: the kernel command line
passes `root=PARTUUID=... rw rootwait init=/sbin/init ... mitigations=off
nokaslr nowatchdog` and the storage
drivers needed to find the root filesystem (AHCI, NVMe, USB storage) plus
ext4 are built in. `kelp-init` mounts the pseudo-filesystems and then
mounts the entries in `/etc/fstab` (resolving `PARTUUID=` through
`/sys/class/block/*/uevent`, with no udev needed), so the ESP is available at
`/boot`. Because `/boot` is the ESP and `/boot/vmlinuz-linux` is
present in the live initramfs, the installer can copy the kernel from the
running live system.

Account setup is optional and explicit: the base image ships `/etc/shadow`
with a locked root entry, `/etc/securetty` and `/etc/skel`. With
`--root-password` (or `root_password=` in `--config`), the installer hashes
the password with BusyBox `cryptpw -m sha512` (sent on stdin, never argv),
updates `/etc/shadow` (mode 0600), and replaces the installed
`services.toml` with getty entries that invoke `/bin/login` instead of the
live `getty -n -l /bin/sh` shell. `--user NAME --user-password PW` also adds
UID/GID 1000 in `/etc/passwd`/`/etc/group`/`/etc/shadow`, creates a mode-0700
home directory owned by that user and copies `/etc/skel`. `--config FILE`
accepts scripted `key=value` settings and CLI flags override them. Without
`--root-password`, the installed console stays passwordless like the live
ISO.

## Testing

- `cargo test --workspace --locked`: 40 unit tests + 16 CLI end-to-end tests
  for `dive` (real `.prg` archives in a temporary repository; dependency
  ordering, versioned dependency constraints, cycle/missing-dep errors,
  corrupt-archive failure before any write, shared-file preservation on
  removal, reverse-dependency refusal, upgrade order, repos.conf,
  search/info/sync/clean/history/existence-only verify, and simulated
  crash-recovery rollback for install/upgrade/remove), 8 tests for
  `kelp-init`'s TOML parser, fstab/options handling, one-shot service logic
  and signal mapping, and 16 tests for `kelp-install` (GPT encoding/CRCs,
  partition naming, hostname/user validation, config parsing, fstab/Limine
  config, shadow updates, skeleton copying and login service config).
  Version handling lives in `dive/src/version.rs` (dpkg-style comparison with
  epochs and `~` pre-releases) and `resolve.rs` (`Dep` specs `<`, `<=`, `=`,
  `>=`, `>`).
- Shell/Python syntax checks for every script.
- QEMU smoke test boots the ISO with 512 MB RAM on both BIOS and UEFI,
  waits for `kelp-init: boot complete`, runs commands in the serial shell
  (`cat /etc/os-release`, `uname -r`, `dive --version`, `dive list`,
  `/proc/swaps`, `ip -4 addr show dev eth0`, `/etc/resolv.conf`, `free -m`,
  BORE/THP/split-lock sysfs checks) between `__SMOKE_BEGIN__`/`__SMOKE_DONE__`
  markers, checks the installed package set, active zram swap and DHCP lease
  on an emulated e1000 NIC, asserts the Intel firmware set and RTL8822BU firmware,
  `wpa_supplicant` and its example config, loads
  `cfg80211`/`mac80211`/`iwlwifi`/`iwlmvm`/`iwlmld`/`iwldvm` and
  `rtw88_core`/`rtw88_usb`/`rtw88_8822b`/`rtw88_8822bu` via BusyBox
  `modprobe` against the installed `modules.dep`, and powers off with
  `poweroff -f`.
- `scripts/install-test.py` boots the live ISO, installs to a 4 GiB sparse
  disk with a root password and a normal user, reboots the installed system,
  logs in as root over the serial getty, and asserts fstab PARTUUIDs,
  `root=PARTUUID=` cmdline, `/etc/shadow` hashes and permissions, the user
  account and home, `/etc/skel` IceWM/underterm defaults, zram, `/boot` ESP
  contents (`limine.conf`), AMDGPU Polaris and RTL8822BU Wi-Fi
  firmware/modules/supplicant, the X11 desktop binaries and `dive`.
- `scripts/desktop-smoke.py` boots the live ISO with 1024 MB RAM, starts
  `kelp-startx`, checks Xorg/IceWM/underterm and a GLX context, then runs a
  non-root X11 smoke test (`scripts/nonroot-x-smoke.py`). The workflow step is
  currently non-blocking (`continue-on-error`) so its log is reported without
  holding up package publication.
- `scripts/flatpak-smoke.py` boots the live ISO, serves the freshly built
  `build/repo` over QEMU user networking (`--repo`, guest URL
  `http://10.0.2.2:PORT`), writes it to `/etc/dive/repos.conf`, runs
  `dive sync` and `dive add flatpak`, and checks `dive list`, `flatpak
  --version`, `bwrap --version`, `flatpak --user remotes`, `flatpak --help`
  and a real `bwrap --ro-bind / / --dev /dev --proc /proc ...` sandbox. It is
  also `continue-on-error` while the runtime check stabilizes.
