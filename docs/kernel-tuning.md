# Kernel tuning notes

Kelp's kernel is Linux 6.18 LTS built by `scripts/build-kernel.sh` from the
pinned source in `config/versions.env`. It stays a **generic x86-64** build
(EFI/boot stubs are pinned to `-march=x86-64 -mtune=generic -mno-avx
-mno-avx2`) so early boot works without AVX; the userland is x86-64-v3
(Haswell floor).

## Patch set

Patches live in `config/kernel/patches/` and are applied in filename order to
the freshly extracted source:

| Patch | Purpose |
| --- | --- |
| `0001-bore-cachy-6.18.71.patch` | **BORE 7.0.4** burst-oriented scheduler (CachyOS default), rebased onto 6.18.71 |
| `0002-kernel-optimize-o3.patch` | Adds upstream-missing `CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE_O3` so the kernel really builds with `-O3` |

`build-kernel.sh` hashes the whole patch directory into `.kelp-patch-hash`
in the extracted tree. If the patches change, it re-extracts the tarball
instead of stacking diffs on an already patched tree. To update Linux or
BORE: bump `LINUX_VERSION` in `config/versions.env`, refresh the source
SHA-256 in `config/sources.sha256`, rebase/regenerate the patches against
that tag, then build `kernel` (CI does this). `gen-config.sh` hashes into
`.kelp-config-hash`; a changed generator re-runs `make defconfig` +
`scripts/config` and `olddefconfig` automatically.

## Configuration highlights

`config/kernel/gen-config.sh` starts from the upstream x86-64 defconfig and
sets:

- **Scheduler / latency**: `CONFIG_SCHED_BORE=y` with
  `CONFIG_MIN_BASE_SLICE_NS=2000000`, `PREEMPT_DYNAMIC=y` with full
  preemption compiled as default (`PREEMPT=y`), `HZ_1000=y`,
  `SCHED_AUTOGROUP`, `SCHED_HRTICK`, `SCHED_SMT`, `SCHED_MC`,
  `SCHED_MM_CID`, `UCLAMP_TASK`. `NO_HZ_IDLE` is kept (not
  `NO_HZ_FULL`, which needs explicit `nohz_full=` and otherwise adds
  context-tracking overhead).
- **Boot image**: the bzImage is zstd-compressed (`CONFIG_KERNEL_ZSTD`,
  `CONFIG_KERNEL_GZIP` off), about 1.5 MB smaller than gzip for this kernel
  and faster to decompress; the initramfs is still a zstd cpio.
- **Speed over hardening**: kernel `-O3`; CPU mitigations, page-table
  isolation, retpoline, KASLR, stack protector, VMAP_STACK, hardened
  usercopy, fortify, init-on-alloc/free, SLUB freelist hardening/randomization,
  page-allocator shuffling, random kmalloc caches, list hardening, audit and
  LSM/sysfs security are disabled; debug info, BTF, tracing, kprobes and
  module signatures are stripped.
- **Memory / I/O**: transparent hugepages `always`, multi-generational LRU
  (`LRU_GEN_ENABLED`), CPU-partial SLUB, io_uring, FUSE passthrough and
  FUSE io_uring, zram with the `ZRAM_BACKEND_ZSTD` compressor compiled in
  (`ZRAM_DEF_COMP_ZSTD`), swap cache/zswap support (zswap left off by default
  because zram already compresses swap).
- **Networking**: BBR and `fq` are compiled in and selected as the defaults
  (`TCP_CONG_BBR`, `DEFAULT_BBR`, `NET_SCH_FQ`, `DEFAULT_FQ`), not modules,
  so they work without automatic module loading in the live image.
- **Compatibility**: `NTSYNC` for Wine/Proton, cgroup v2, namespaces,
  seccomp, overlayfs, ext4/VFAT/ISO9660/squashfs/tmpfs, EFI/VESA/simpledrm
  framebuffer console, virtio, common wired NICs (e1000/e1000e/igb/igc/r8169/
  USB Ethernet) built in, wireless (cfg80211/mac80211) and HDA/USB audio as
  modules. `DRM_AMDGPU` is a module with Display Core enabled and is probed
  by `/etc/kelp/rc` after the root filesystem and Polaris firmware are
  available; Intel and NVIDIA GPU drivers remain disabled. The tiny QEMU/KVM
  DRM drivers (`DRM_BOCHS`, `DRM_VIRTIO_GPU`) are built in so VMs get a real
  `/dev/dri/card0` and the Xorg modesetting driver. USB HID, xHCI/EHCI/OHCI/
  UHCI, PS/2 keyboard, AHCI and NVMe are built in because the live initramfs
  has no udev/module autoloading.

## Boot command line

Live and installed Limine entries pass:

```
preempt=full mitigations=off nokaslr nowatchdog
```

`preempt=full` makes the dynamic preemption mode full at runtime; the other
flags turn off the mitigations the kernel left compiled in and remove the
watchdog overhead. Serial consoles use `console=ttyS0,115200`; the live ISO
also gets `rdinit=/sbin/init`.

## Runtime tuning (`kelp-perf`, `kelp-zram`, `kelp-bench`)

`/etc/kelp/rc` calls `/usr/bin/kelp-perf --boot`, which reads the profile from
`/etc/kelp/perf.conf` (default: `performance`) and applies best-effort
sysfs/sysctl settings. Missing files are skipped so a trimmed kernel still
boots. Profiles can be switched at runtime with `kelp-perf balanced` or
`kelp-perf powersave`; `kelp-perf status` prints the active profile and key
values. The performance profile applies the conservative set below:

| Knob | Value | Why |
| --- | --- | --- |
| `vm/swappiness` | `100` | prefer zram swap over evicting file cache |
| `vm/page-cluster` | `0` | no swap readahead |
| `vm/vfs_cache_pressure` | `50` | keep dentry/inode cache |
| `transparent_hugepage/enabled` | `always` | THP even below 512 MB RAM (kernel default turns it off) |
| `transparent_hugepage/defrag` | `madvise` | match CachyOS default |
| `vm/dirty_ratio` | `10` | batch writeback |
| `vm/dirty_background_ratio` | `5` | batch background writeback |
| `vm/dirty_writeback_centisecs` | `1000` | flush dirty pages less often |
| `vm/dirty_expire_centisecs` | `3000` | keep dirty data a little longer |
| `vm/max_map_count` | `1048576` | room for games/modern JIT mappings |
| `kernel/split_lock_mitigate` | `0` | no split-lock trap overhead |
| `kernel/sched_child_runs_first` | `1` | newly forked shell commands/apps start first |
| `net/core/default_qdisc` | `fq` | low-latency queueing (built in and default) |
| `net/ipv4/tcp_congestion_control` | `bbr` | throughput/latency (built in and default) |
| `net/ipv4/tcp_slow_start_after_idle` | `0` | keep the congestion window across idle pauses |
| `net/ipv4/tcp_fastopen` | `3` | client + server TCP Fast Open where supported |
| `net/core/somaxconn` | `4096` | accept queue headroom |
| `net/core/netdev_max_backlog` | `5000` | packet backlog headroom |
| CPU `scaling_governor` / EPP | `performance` | full clocks where firmware exposes it |
| block `queue/scheduler` | `none` (non-rotational), `mq-deadline` (rotational) | cut I/O scheduling overhead; skipped for devices without an elevator |
| block `read_ahead_kb` | `128` (SSD), `512` (HDD) | modest sequential readahead |

The earlier oversized TCP buffers, inotify limits, watermark/compaction and
queue micro-tuning knobs were dropped after review: they were redundant with
the compiled-in defaults or too risky across kernels and storage devices.
`balanced` lowers swappiness/writeback aggressiveness and uses `schedutil`,
while `powersave` uses `powersave`/power EPP and `madvise` THP.

zram swap (`zstd`, 50% of RAM capped at 4 GiB) is managed by
`/usr/bin/kelp-zram` (called as `kelp-zram start` from `/etc/kelp/rc`) using
`/etc/kelp/zram.conf` as an override. `kelp-zram status`, `resize SIZE_MB`
and `stop` are available at runtime. The kernel carries the zstd zram backend
explicitly; earlier 6.18 configs only had the default lzo-rle backend, so a
plain `zstd` write silently fell back.

`kelp-bench` runs a quick dependency-light CPU/memory/disk smoke benchmark
using BusyBox `dd`, `awk`, `sed`, `tail` and OpenSSL (when present). It is
also available from the IceWM menu and `Super+b`.

`kelp-init` also bounds RAM-backed filesystems: `/run` 64 MiB, `/tmp` 1 GiB
and `/dev/shm` 50% of RAM. The limits are ceilings, not reservations, so they
cost nothing at idle while stopping a runaway log, build or shared-memory
segment from consuming all RAM.

Every write is best-effort: this also covers live media, VMs and trimmed
kernels without cpufreq or optional sysctls.
