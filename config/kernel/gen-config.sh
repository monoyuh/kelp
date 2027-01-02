#!/usr/bin/env bash
# Kelp Linux — generate the kernel configuration.
#
# Starts from the upstream x86_64 defconfig (broad hardware coverage, most
# drivers as modules so unused hardware costs nothing) and tunes it for a
# daily-driver desktop: full preemption is selectable on the command line,
# zram/zstd swap compression, NT synchronization primitives for Wine/Proton,
# and no debug/tracing payload.
#
# Usage: gen-config.sh <kernel-source-dir> <output-config>
set -euo pipefail

KERNEL_DIR="$1"
OUTPUT="$2"

cd "$KERNEL_DIR"
make ARCH=x86_64 defconfig

enable()  { ./scripts/config --enable "$@"; }
disable() { ./scripts/config --disable "$@"; }
module_() { ./scripts/config --module "$@"; }

# ------------------------------------------------------------ boot & initrd
enable CONFIG_BLK_DEV_INITRD
enable CONFIG_RD_GZIP
enable CONFIG_RD_ZSTD
# Compress the kernel image itself with zstd: it is about 1.5 MB smaller than
# gzip for this kernel, decompresses several times faster at boot, and the host
# zstd tool is already required to build the initramfs.
enable CONFIG_KERNEL_ZSTD
disable CONFIG_KERNEL_GZIP
enable CONFIG_MODULES
enable CONFIG_MODULE_UNLOAD
# Keep the kernel generic x86-64. The host toolchain supports -march=native,
# so guard against ever silently building a host-specific kernel.
disable CONFIG_X86_NATIVE_CPU
# Firmware loader stays built in so GPU modules can request blobs from
# /lib/firmware once the root filesystem is mounted.
enable CONFIG_FW_LOADER

# ------------------------------------------------------- desktop scheduling
# PREEMPT_DYNAMIC: choose at boot between none/voluntary/full; the live ISO
# passes preempt=full for snappy interactivity, servers can stay lazy.
# Compile with full preemption as the default, like CachyOS. Keep NO_HZ_IDLE:
# NO_HZ_FULL only does anything with nohz_full= and otherwise adds context
# tracking overhead.
enable CONFIG_PREEMPT_DYNAMIC
enable CONFIG_PREEMPT
disable CONFIG_PREEMPT_NONE
disable CONFIG_PREEMPT_VOLUNTARY
disable CONFIG_PREEMPT_LAZY
enable CONFIG_HZ_1000
disable CONFIG_HZ_300
disable CONFIG_HZ_250
disable CONFIG_HZ_100
disable CONFIG_NO_HZ_FULL
enable CONFIG_NO_HZ_IDLE
enable CONFIG_SCHED_AUTOGROUP
enable CONFIG_SCHED_HRTICK
enable CONFIG_SCHED_SMT
enable CONFIG_SCHED_MC
enable CONFIG_SCHED_MM_CID
enable CONFIG_UCLAMP_TASK
enable CONFIG_UCLAMP_TASK_GROUP
# kelp-perf selects mq-deadline for rotational disks; keep it built in
# explicitly instead of relying on its default-y. Kyber is unused.
enable CONFIG_MQ_IOSCHED_DEADLINE
disable CONFIG_MQ_IOSCHED_KYBER

# CPU frequency: start in the performance governor from the first instant,
# before /etc/kelp/rc runs kelp-perf. Keep schedutil (balanced profile) and
# powersave (powersave profile) built in so all profiles can switch at
# runtime; ondemand/conservative are unused.
enable CONFIG_CPU_FREQ
disable CONFIG_CPU_FREQ_DEFAULT_GOV_USERSPACE
disable CONFIG_CPU_FREQ_DEFAULT_GOV_ONDEMAND
disable CONFIG_CPU_FREQ_DEFAULT_GOV_CONSERVATIVE
disable CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL
disable CONFIG_CPU_FREQ_DEFAULT_GOV_POWERSAVE
enable CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE
enable CONFIG_CPU_FREQ_GOV_PERFORMANCE
enable CONFIG_CPU_FREQ_GOV_SCHEDUTIL
enable CONFIG_CPU_FREQ_GOV_POWERSAVE
disable CONFIG_CPU_FREQ_GOV_ONDEMAND
disable CONFIG_CPU_FREQ_GOV_CONSERVATIVE

# BORE (Burst-Oriented Response Enhancer): the CachyOS default scheduler.
# Interactive tasks that sleep often get a shorter effective slice than
# CPU-bound bursty tasks, keeping terminals and games responsive under load.
# The patch lives in config/kernel/patches/ and is applied by build-kernel.sh.
enable CONFIG_SCHED_BORE
./scripts/config --set-val CONFIG_MIN_BASE_SLICE_NS 2000000

# --------------------------------------------------- speed over security
# Performance is Kelp's first priority. Build the kernel at -O3 and strip
# exploit mitigations, stack protector, KASLR, hardened allocator/copy checks,
# audit and LSM layers. Boot entries also pass "mitigations=off nokaslr".
disable CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE
disable CONFIG_CC_OPTIMIZE_FOR_SIZE
enable CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE_O3
disable CONFIG_CPU_MITIGATIONS
disable CONFIG_PAGE_TABLE_ISOLATION
disable CONFIG_RETPOLINE
disable CONFIG_MITIGATION_RETPOLINE
disable CONFIG_RANDOMIZE_BASE
disable CONFIG_RANDOMIZE_MEMORY
# CET/IBT instruments indirect branches with ENDBR and needs objtool; like
# the other hardening features it is off for speed.
disable CONFIG_X86_KERNEL_IBT
disable CONFIG_X86_USER_SHADOW_STACK
disable CONFIG_STACKPROTECTOR
disable CONFIG_STACKPROTECTOR_REGULAR
disable CONFIG_STACKPROTECTOR_STRONG
disable CONFIG_VMAP_STACK
disable CONFIG_HARDENED_USERCOPY
disable CONFIG_FORTIFY_SOURCE
disable CONFIG_INIT_ON_ALLOC_DEFAULT_ON
disable CONFIG_INIT_ON_FREE_DEFAULT_ON
disable CONFIG_INIT_STACK_ALL_ZERO
enable CONFIG_INIT_STACK_NONE
disable CONFIG_ZERO_CALL_USED_REGS
disable CONFIG_SLAB_FREELIST_HARDENED
disable CONFIG_SLAB_FREELIST_RANDOM
disable CONFIG_SHUFFLE_PAGE_ALLOCATOR
disable CONFIG_RANDOM_KMALLOC_CACHES
disable CONFIG_BUG_ON_DATA_CORRUPTION
disable CONFIG_DEBUG_LIST
disable CONFIG_LIST_HARDENED
disable CONFIG_SCHED_STACK_END_CHECK
disable CONFIG_AUDIT
disable CONFIG_AUDITSYSCALL
disable CONFIG_SECURITY
disable CONFIG_SECURITYFS

# Wine/Proton: NT synchronization primitives (ntsync) avoid spin-waiting.
enable CONFIG_NTSYNC

# Containers, sandboxes and modern browsers.
enable CONFIG_CGROUPS
enable CONFIG_CGROUP_PIDS
enable CONFIG_CGROUP_FREEZER
enable CONFIG_CGROUP_CPUACCT
enable CONFIG_MEMCG
enable CONFIG_NAMESPACES
enable CONFIG_NET_NS
enable CONFIG_PID_NS
enable CONFIG_IPC_NS
enable CONFIG_UTS_NS
enable CONFIG_USER_NS
enable CONFIG_POSIX_MQUEUE
enable CONFIG_SECCOMP
enable CONFIG_SECCOMP_FILTER

# ------------------------------------------------------------- filesystems
enable CONFIG_EXT4_FS
enable CONFIG_VFAT_FS
enable CONFIG_ISO9660_FS
enable CONFIG_FUSE_FS
enable CONFIG_OVERLAY_FS
enable CONFIG_BLK_DEV_LOOP
enable CONFIG_SQUASHFS
enable CONFIG_TMPFS
enable CONFIG_TMPFS_XATTR
enable CONFIG_PROC_FS
enable CONFIG_SYSFS
enable CONFIG_DEVTMPFS
enable CONFIG_DEVTMPFS_MOUNT
# Additional filesystems (btrfs, XFS, NTFS3) are left out until their
# userspace tools are packaged; keeping them out cuts kernel build time and
# initramfs size. They are one-line module_ entries when needed.
disable CONFIG_BTRFS_FS
disable CONFIG_XFS_FS
disable CONFIG_NTFS3_FS

# Low-memory machines: zram swap compressed with zstd. In 6.18 the
# compressor backends are separate Kconfig symbols; without
# ZRAM_BACKEND_ZSTD the kernel only exposes lzo-rle and /etc/kelp/rc's
# request for zstd silently disappears.
enable CONFIG_ZRAM
enable CONFIG_ZRAM_WRITEBACK
enable CONFIG_ZRAM_BACKEND_ZSTD
enable CONFIG_ZRAM_BACKEND_LZ4
enable CONFIG_ZRAM_DEF_COMP_ZSTD
enable CONFIG_ZSMALLOC
enable CONFIG_CRYPTO_LZ4
enable CONFIG_CRYPTO_ZSTD
# zswap stays available but off by default: zram already compresses swap,
# so a second compressed cache would only duplicate pages in RAM.
disable CONFIG_ZSWAP_DEFAULT_ON
enable CONFIG_ZSWAP
enable CONFIG_FRONTSWAP

# ------------------------------------------------------ memory & I/O speed
# CachyOS defaults that pay off on a desktop: transparent hugepages for all
# allocations, multigenerational LRU, CPU-partial SLUB, io_uring and FUSE
# passthrough/io_uring. The rest of CachyOS's memory tuning is runtime
# sysctl knobs applied by /etc/kelp/rc.
enable CONFIG_TRANSPARENT_HUGEPAGE
enable CONFIG_TRANSPARENT_HUGEPAGE_ALWAYS
disable CONFIG_TRANSPARENT_HUGEPAGE_MADVISE
disable CONFIG_TRANSPARENT_HUGEPAGE_NEVER
# With THP=always, let khugepaged collapse read-only executable/library
# mappings into 2 MiB pages too, cutting iTLB misses in large apps.
enable CONFIG_READ_ONLY_THP_FOR_FS
enable CONFIG_LRU_GEN
enable CONFIG_LRU_GEN_ENABLED
disable CONFIG_LRU_GEN_STATS
enable CONFIG_SLUB_CPU_PARTIAL
enable CONFIG_IO_URING
enable CONFIG_FUSE_PASSTHROUGH
enable CONFIG_FUSE_IO_URING

# --------------------------------------------------- console, EFI and video
enable CONFIG_VT
enable CONFIG_VT_CONSOLE
enable CONFIG_SERIAL_8250
enable CONFIG_SERIAL_8250_CONSOLE
enable CONFIG_EFI
enable CONFIG_EFI_STUB
# Framebuffer console: UEFI machines lose VGA text mode, so the console must
# be able to run on top of efifb/simpledrm (fbcon via DRM fbdev emulation).
enable CONFIG_FB
enable CONFIG_FB_EFI
enable CONFIG_FB_VESA
enable CONFIG_DRM
enable CONFIG_DRM_SIMPLEDRM
enable CONFIG_DRM_FBDEV_EMULATION
enable CONFIG_FRAMEBUFFER_CONSOLE
enable CONFIG_SYSFB_SIMPLEFB
enable CONFIG_INPUT_EVDEV
# AMDGPU is built as a module, not built-in: installed systems boot without
# an initramfs, so probing must wait until /etc/kelp/rc has the root
# filesystem (and /lib/firmware for the Polaris blobs) mounted and runs
# modprobe amdgpu. Display Core (DC) provides the Polaris HDMI/DP modesetting
# path. Intel and NVIDIA hardware drivers remain disabled. The paravirtual
# QEMU/KVM display drivers are tiny and built in, so the X11 smoke test and
# VMs get a real DRM card + modesetting even without AMD hardware.
module_ CONFIG_DRM_AMDGPU
enable CONFIG_DRM_AMD_DC
disable CONFIG_DRM_I915
disable CONFIG_DRM_NOUVEAU
enable CONFIG_DRM_BOCHS
enable CONFIG_DRM_VIRTIO_GPU
module_ CONFIG_SND_HDA_INTEL
module_ CONFIG_SND_USB_AUDIO
# Built in, not modules: the live initramfs has no udev/modprobe, so the
# console needs keyboard, USB host and disk drivers present at boot on real
# hardware. (A module that is never loaded is the same as no driver.)
enable CONFIG_HID
enable CONFIG_HID_GENERIC
enable CONFIG_USB_HID
enable CONFIG_USB
enable CONFIG_USB_XHCI_HCD
enable CONFIG_USB_EHCI_HCD
enable CONFIG_USB_OHCI_HCD
enable CONFIG_USB_UHCI_HCD
enable CONFIG_USB_STORAGE
enable CONFIG_SERIO
enable CONFIG_SERIO_I8042
enable CONFIG_INPUT_KEYBOARD
enable CONFIG_KEYBOARD_ATKBD
# PS/2 touchpads are common on laptops and there is no udev to autoload the
# module, so build psmouse and its touchpad protocol handlers in.
enable CONFIG_MOUSE_PS2
enable CONFIG_MOUSE_PS2_ALPS
enable CONFIG_MOUSE_PS2_SYNAPTICS
enable CONFIG_MOUSE_PS2_ELANTECH
enable CONFIG_MOUSE_PS2_TRACKPOINT
enable CONFIG_SATA_AHCI
enable CONFIG_BLK_DEV_NVME

# ---------------------------------------------------- networking & wireless
enable CONFIG_NET
enable CONFIG_INET
enable CONFIG_PACKET
enable CONFIG_UNIX
# Make BBR + fq the compile-time defaults instead of only best-effort
# runtime sysctls: the sysctl path is harmless when the options are
# modules, but with no modprobe/udev in the live initramfs those modules
# are never loaded. Built in here, with rc re-applying the same choices.
enable CONFIG_TCP_CONG_ADVANCED
enable CONFIG_TCP_CONG_BBR
enable CONFIG_DEFAULT_BBR
enable CONFIG_NET_SCHED
enable CONFIG_NET_SCH_FQ
enable CONFIG_NET_SCH_DEFAULT
enable CONFIG_DEFAULT_FQ
module_ CONFIG_CFG80211
module_ CONFIG_MAC80211
enable CONFIG_WLAN
# Intel Wi-Fi ships in the live ISO: linux-firmware-iwlwifi provides the
# firmware and wpa_supplicant the userspace client. The iwlwifi family stays
# modular and /etc/kelp/hw-probe.sh loads it at boot only when an Intel
# wireless PCI device and the firmware blobs are present, so other machines
# never probe the driver.
enable CONFIG_WLAN_VENDOR_INTEL
module_ CONFIG_IWLWIFI
module_ CONFIG_IWLDVM
module_ CONFIG_IWLMVM
module_ CONFIG_IWLMLD
# Wired NIC drivers are built in: the live initramfs has no udev/modprobe,
# so otherwise `udhcpc -i eth0` would find no interface on real hardware.
enable CONFIG_VIRTIO_NET
enable CONFIG_E1000
enable CONFIG_E1000E
enable CONFIG_IGB
enable CONFIG_IGC
enable CONFIG_R8169
enable CONFIG_USB_RTL8152
enable CONFIG_USB_USBNET
enable CONFIG_USB_NET_AX8817X
enable CONFIG_USB_NET_CDCETHER
enable CONFIG_USB_NET_CDC_NCM
enable CONFIG_USB_NET_RNDIS_HOST
enable CONFIG_VIRTIO_PCI
enable CONFIG_VIRTIO_BLK
enable CONFIG_VIRTIO_CONSOLE

# ------------------------------------------------------------- trim payload
disable CONFIG_DEBUG_INFO
disable CONFIG_DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT
disable CONFIG_DEBUG_INFO_DWARF4
disable CONFIG_DEBUG_INFO_DWARF5
disable CONFIG_DEBUG_INFO_BTF
disable CONFIG_DEBUG_KERNEL
# Accounting/profiling hooks that x86_64 defconfig leaves enabled even
# without DEBUG_KERNEL; nothing in Kelp consumes them, so drop their
# scheduler and syscall-path work. NFS_V4 also selects KEYS, so removing NFS
# finally lets the CONFIG_KEYS trim above take effect.
disable CONFIG_SCHEDSTATS
disable CONFIG_TASKSTATS
disable CONFIG_TASK_DELAY_ACCT
disable CONFIG_TASK_XACCT
disable CONFIG_TASK_IO_ACCOUNTING
disable CONFIG_BSD_PROCESS_ACCT
disable CONFIG_PROFILING
disable CONFIG_KEXEC
disable CONFIG_KEXEC_FILE
disable CONFIG_PSI
disable CONFIG_CGROUP_DEBUG
disable CONFIG_PM_DEBUG
disable CONFIG_PM_TRACE_RTC
# No NFS/9p mounts and no iptables/nftables tooling are packaged.
disable CONFIG_NFS_FS
disable CONFIG_ROOT_NFS
disable CONFIG_NET_9P
disable CONFIG_NET_9P_VIRTIO
disable CONFIG_9P_FS
disable CONFIG_NETFILTER
# ALSA playback/capture does not need the MIDI sequencer, its dummy client,
# the hrtimer timer backend or the HD-audio debug hwdep interface.
disable CONFIG_SND_SEQUENCER
disable CONFIG_SND_SEQ_DUMMY
disable CONFIG_SND_HRTIMER
disable CONFIG_SND_HDA_HWDEP
disable CONFIG_FTRACE
disable CONFIG_TRACING
disable CONFIG_KPROBES
disable CONFIG_UPROBES
disable CONFIG_KCOV
disable CONFIG_GDB_SCRIPTS
disable CONFIG_KALLSYMS_ALL
disable CONFIG_KEYS
disable CONFIG_SECURITY_LOCKDOWN_LSM
disable CONFIG_MODULE_SIG
disable CONFIG_MODULE_SIG_ALL
disable CONFIG_SYSTEM_TRUSTED_KEYRING
disable CONFIG_SYSTEM_BLACKLIST_KEYRING
disable CONFIG_SYSTEM_REVOCATION_LIST
disable CONFIG_MAGIC_SYSRQ
disable CONFIG_SUSPEND
disable CONFIG_HIBERNATION
disable CONFIG_BLK_DEV_DRM
disable CONFIG_DRM_LEGACY
disable CONFIG_WERROR
./scripts/config --set-str CONFIG_SYSTEM_TRUSTED_KEYS ""
./scripts/config --set-str CONFIG_SYSTEM_REVOCATION_KEYS ""
./scripts/config --set-str CONFIG_LOCALVERSION "-kelp"

make ARCH=x86_64 olddefconfig
if [ "$(readlink -f .config)" != "$(readlink -f "$OUTPUT")" ]; then
    cp .config "$OUTPUT"
fi

echo "Kernel config generated: $OUTPUT ($(wc -l < "$OUTPUT") lines)"
