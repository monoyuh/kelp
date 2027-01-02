//! Kernel configuration generator for Kelp Linux.
//!
//! Starts from the upstream x86_64 `defconfig`, applies the option set below
//! directly to `.config` (the same edits the old `scripts/config` invocations
//! made), and lets `make olddefconfig` resolve dependencies and drop symbols
//! that the kernel does not know about.
//!
//! Keeping the option set in Rust makes it testable without a kernel tree and
//! removes a shell-script dependency from the build.

/// One `.config` edit, mirroring the kernel's `scripts/config` commands.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Setting {
    /// `CONFIG_FOO=y`
    Enable(&'static str),
    /// `# CONFIG_FOO is not set`
    Disable(&'static str),
    /// `CONFIG_FOO=m`
    Module(&'static str),
    /// `CONFIG_FOO=<integer>`
    SetValue(&'static str, &'static str),
    /// `CONFIG_FOO="<string>"`
    SetString(&'static str, &'static str),
}

/// Kelp's kernel tuning set, applied in order after `make defconfig`.
///
/// This is a direct port of the original shell generator; edit it with the
/// same care as kernel Kconfig (each symbol still needs to exist in the
/// patched kernel tree or `olddefconfig` will drop it).
pub const SETTINGS: &[Setting] = &[
    // ------------------------------------------------------------ boot & initrd
    Setting::Enable("CONFIG_BLK_DEV_INITRD"),
    Setting::Enable("CONFIG_RD_GZIP"),
    Setting::Enable("CONFIG_RD_ZSTD"),
    // Compress the kernel image itself with zstd: it is about 1.5 MB smaller than
    // gzip for this kernel, decompresses several times faster at boot, and the host
    // zstd tool is already required to build the initramfs.
    Setting::Enable("CONFIG_KERNEL_ZSTD"),
    Setting::Disable("CONFIG_KERNEL_GZIP"),
    Setting::Enable("CONFIG_MODULES"),
    Setting::Enable("CONFIG_MODULE_UNLOAD"),
    // Keep the kernel generic x86-64. The host toolchain supports -march=native,
    // so guard against ever silently building a host-specific kernel.
    Setting::Disable("CONFIG_X86_NATIVE_CPU"),
    // Firmware loader stays built in so GPU modules can request blobs from
    // /lib/firmware once the root filesystem is mounted.
    Setting::Enable("CONFIG_FW_LOADER"),

    // ------------------------------------------------------- desktop scheduling
    // PREEMPT_DYNAMIC: choose at boot between none/voluntary/full; the live ISO
    // passes preempt=full for snappy interactivity, servers can stay lazy.
    // Compile with full preemption as the default, like CachyOS. Keep NO_HZ_IDLE:
    // NO_HZ_FULL only does anything with nohz_full= and otherwise adds context
    // tracking overhead.
    Setting::Enable("CONFIG_PREEMPT_DYNAMIC"),
    Setting::Enable("CONFIG_PREEMPT"),
    Setting::Disable("CONFIG_PREEMPT_NONE"),
    Setting::Disable("CONFIG_PREEMPT_VOLUNTARY"),
    Setting::Disable("CONFIG_PREEMPT_LAZY"),
    Setting::Enable("CONFIG_HZ_1000"),
    Setting::Disable("CONFIG_HZ_300"),
    Setting::Disable("CONFIG_HZ_250"),
    Setting::Disable("CONFIG_HZ_100"),
    Setting::Disable("CONFIG_NO_HZ_FULL"),
    Setting::Enable("CONFIG_NO_HZ_IDLE"),
    Setting::Enable("CONFIG_SCHED_AUTOGROUP"),
    Setting::Enable("CONFIG_SCHED_HRTICK"),
    Setting::Enable("CONFIG_SCHED_SMT"),
    Setting::Enable("CONFIG_SCHED_MC"),
    Setting::Enable("CONFIG_SCHED_MM_CID"),
    Setting::Enable("CONFIG_UCLAMP_TASK"),
    Setting::Enable("CONFIG_UCLAMP_TASK_GROUP"),
    // kelp-perf selects mq-deadline for rotational disks; keep it built in
    // explicitly instead of relying on its default-y. Kyber is unused.
    Setting::Enable("CONFIG_MQ_IOSCHED_DEADLINE"),
    Setting::Disable("CONFIG_MQ_IOSCHED_KYBER"),

    // CPU frequency: start in the performance governor from the first instant,
    // before /etc/kelp/rc runs kelp-perf. Keep schedutil (balanced profile) and
    // powersave (powersave profile) built in so all profiles can switch at
    // runtime; ondemand/conservative are unused.
    Setting::Enable("CONFIG_CPU_FREQ"),
    Setting::Disable("CONFIG_CPU_FREQ_DEFAULT_GOV_USERSPACE"),
    Setting::Disable("CONFIG_CPU_FREQ_DEFAULT_GOV_ONDEMAND"),
    Setting::Disable("CONFIG_CPU_FREQ_DEFAULT_GOV_CONSERVATIVE"),
    Setting::Disable("CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL"),
    Setting::Disable("CONFIG_CPU_FREQ_DEFAULT_GOV_POWERSAVE"),
    Setting::Enable("CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE"),
    Setting::Enable("CONFIG_CPU_FREQ_GOV_PERFORMANCE"),
    Setting::Enable("CONFIG_CPU_FREQ_GOV_SCHEDUTIL"),
    Setting::Enable("CONFIG_CPU_FREQ_GOV_POWERSAVE"),
    Setting::Disable("CONFIG_CPU_FREQ_GOV_ONDEMAND"),
    Setting::Disable("CONFIG_CPU_FREQ_GOV_CONSERVATIVE"),

    // BORE (Burst-Oriented Response Enhancer): the CachyOS default scheduler.
    // Interactive tasks that sleep often get a shorter effective slice than
    // CPU-bound bursty tasks, keeping terminals and games responsive under load.
    // The patch lives in config/kernel/patches/ and is applied by build-kernel.sh.
    Setting::Enable("CONFIG_SCHED_BORE"),
    Setting::SetValue("CONFIG_MIN_BASE_SLICE_NS", "2000000"),

    // --------------------------------------------------- speed over security
    // Performance is Kelp's first priority. Build the kernel at -O3 and strip
    // exploit mitigations, stack protector, KASLR, hardened allocator/copy checks,
    // audit and LSM layers. Boot entries also pass "mitigations=off nokaslr".
    Setting::Disable("CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE"),
    Setting::Disable("CONFIG_CC_OPTIMIZE_FOR_SIZE"),
    Setting::Enable("CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE_O3"),
    Setting::Disable("CONFIG_CPU_MITIGATIONS"),
    Setting::Disable("CONFIG_PAGE_TABLE_ISOLATION"),
    Setting::Disable("CONFIG_RETPOLINE"),
    Setting::Disable("CONFIG_MITIGATION_RETPOLINE"),
    Setting::Disable("CONFIG_RANDOMIZE_BASE"),
    Setting::Disable("CONFIG_RANDOMIZE_MEMORY"),
    // CET/IBT instruments indirect branches with ENDBR and needs objtool; like
    // the other hardening features it is off for speed.
    Setting::Disable("CONFIG_X86_KERNEL_IBT"),
    Setting::Disable("CONFIG_X86_USER_SHADOW_STACK"),
    // Split/bus-lock detection installs a #AC trap handler and programs
    // MSR_TEST_CTRL on CPUs that advertise the feature, even in warn mode.
    // Compile it out instead of only disabling it via the boot cmdline, so
    // unaligned atomic accesses never take the #AC path and the sysctl and
    // per-CPU setup code disappear.
    Setting::Disable("CONFIG_X86_BUS_LOCK_DETECT"),
    Setting::Disable("CONFIG_STACKPROTECTOR"),
    Setting::Disable("CONFIG_STACKPROTECTOR_REGULAR"),
    Setting::Disable("CONFIG_STACKPROTECTOR_STRONG"),
    Setting::Disable("CONFIG_VMAP_STACK"),
    Setting::Disable("CONFIG_HARDENED_USERCOPY"),
    Setting::Disable("CONFIG_FORTIFY_SOURCE"),
    Setting::Disable("CONFIG_INIT_ON_ALLOC_DEFAULT_ON"),
    Setting::Disable("CONFIG_INIT_ON_FREE_DEFAULT_ON"),
    Setting::Disable("CONFIG_INIT_STACK_ALL_ZERO"),
    Setting::Enable("CONFIG_INIT_STACK_NONE"),
    Setting::Disable("CONFIG_ZERO_CALL_USED_REGS"),
    Setting::Disable("CONFIG_SLAB_FREELIST_HARDENED"),
    Setting::Disable("CONFIG_SLAB_FREELIST_RANDOM"),
    Setting::Disable("CONFIG_SHUFFLE_PAGE_ALLOCATOR"),
    Setting::Disable("CONFIG_RANDOM_KMALLOC_CACHES"),
    Setting::Disable("CONFIG_BUG_ON_DATA_CORRUPTION"),
    Setting::Disable("CONFIG_DEBUG_LIST"),
    Setting::Disable("CONFIG_LIST_HARDENED"),
    Setting::Disable("CONFIG_SCHED_STACK_END_CHECK"),
    Setting::Disable("CONFIG_AUDIT"),
    Setting::Disable("CONFIG_AUDITSYSCALL"),
    Setting::Disable("CONFIG_SECURITY"),
    Setting::Disable("CONFIG_SECURITYFS"),

    // Wine/Proton: NT synchronization primitives (ntsync) avoid spin-waiting.
    Setting::Enable("CONFIG_NTSYNC"),

    // Containers, sandboxes and modern browsers.
    Setting::Enable("CONFIG_CGROUPS"),
    Setting::Enable("CONFIG_CGROUP_PIDS"),
    Setting::Enable("CONFIG_CGROUP_FREEZER"),
    Setting::Enable("CONFIG_CGROUP_CPUACCT"),
    Setting::Enable("CONFIG_MEMCG"),
    Setting::Enable("CONFIG_NAMESPACES"),
    Setting::Enable("CONFIG_NET_NS"),
    Setting::Enable("CONFIG_PID_NS"),
    Setting::Enable("CONFIG_IPC_NS"),
    Setting::Enable("CONFIG_UTS_NS"),
    Setting::Enable("CONFIG_USER_NS"),
    Setting::Enable("CONFIG_POSIX_MQUEUE"),
    Setting::Enable("CONFIG_SECCOMP"),
    Setting::Enable("CONFIG_SECCOMP_FILTER"),

    // ------------------------------------------------------------- filesystems
    Setting::Enable("CONFIG_EXT4_FS"),
    Setting::Enable("CONFIG_VFAT_FS"),
    Setting::Enable("CONFIG_ISO9660_FS"),
    Setting::Enable("CONFIG_FUSE_FS"),
    Setting::Enable("CONFIG_OVERLAY_FS"),
    Setting::Enable("CONFIG_BLK_DEV_LOOP"),
    Setting::Enable("CONFIG_SQUASHFS"),
    Setting::Enable("CONFIG_TMPFS"),
    Setting::Enable("CONFIG_TMPFS_XATTR"),
    Setting::Enable("CONFIG_PROC_FS"),
    Setting::Enable("CONFIG_SYSFS"),
    Setting::Enable("CONFIG_DEVTMPFS"),
    Setting::Enable("CONFIG_DEVTMPFS_MOUNT"),
    // Additional filesystems (btrfs, XFS, NTFS3) are left out until their
    // userspace tools are packaged; keeping them out cuts kernel build time and
    // initramfs size. They are one-line module_ entries when needed.
    Setting::Disable("CONFIG_BTRFS_FS"),
    Setting::Disable("CONFIG_XFS_FS"),
    Setting::Disable("CONFIG_NTFS3_FS"),

    // Low-memory machines: zram swap compressed with zstd. In 6.18 the
    // compressor backends are separate Kconfig symbols; without
    // ZRAM_BACKEND_ZSTD the kernel only exposes lzo-rle and /etc/kelp/rc's
    // request for zstd silently disappears.
    Setting::Enable("CONFIG_ZRAM"),
    Setting::Enable("CONFIG_ZRAM_WRITEBACK"),
    Setting::Enable("CONFIG_ZRAM_BACKEND_ZSTD"),
    Setting::Enable("CONFIG_ZRAM_BACKEND_LZ4"),
    Setting::Enable("CONFIG_ZRAM_DEF_COMP_ZSTD"),
    Setting::Enable("CONFIG_ZSMALLOC"),
    Setting::Enable("CONFIG_CRYPTO_LZ4"),
    Setting::Enable("CONFIG_CRYPTO_ZSTD"),
    // zswap stays available but off by default: zram already compresses swap,
    // so a second compressed cache would only duplicate pages in RAM.
    Setting::Disable("CONFIG_ZSWAP_DEFAULT_ON"),
    Setting::Enable("CONFIG_ZSWAP"),
    Setting::Enable("CONFIG_FRONTSWAP"),

    // ------------------------------------------------------ memory & I/O speed
    // CachyOS defaults that pay off on a desktop: transparent hugepages for all
    // allocations, multigenerational LRU, CPU-partial SLUB, io_uring and FUSE
    // passthrough/io_uring. The rest of CachyOS's memory tuning is runtime
    // sysctl knobs applied by /etc/kelp/rc.
    Setting::Enable("CONFIG_TRANSPARENT_HUGEPAGE"),
    Setting::Enable("CONFIG_TRANSPARENT_HUGEPAGE_ALWAYS"),
    Setting::Disable("CONFIG_TRANSPARENT_HUGEPAGE_MADVISE"),
    Setting::Disable("CONFIG_TRANSPARENT_HUGEPAGE_NEVER"),
    // With THP=always, let khugepaged collapse read-only executable/library
    // mappings into 2 MiB pages too, cutting iTLB misses in large apps.
    Setting::Enable("CONFIG_READ_ONLY_THP_FOR_FS"),
    Setting::Enable("CONFIG_LRU_GEN"),
    Setting::Enable("CONFIG_LRU_GEN_ENABLED"),
    Setting::Disable("CONFIG_LRU_GEN_STATS"),
    Setting::Enable("CONFIG_SLUB_CPU_PARTIAL"),
    Setting::Enable("CONFIG_IO_URING"),
    Setting::Enable("CONFIG_FUSE_PASSTHROUGH"),
    Setting::Enable("CONFIG_FUSE_IO_URING"),

    // --------------------------------------------------- console, EFI and video
    Setting::Enable("CONFIG_VT"),
    Setting::Enable("CONFIG_VT_CONSOLE"),
    Setting::Enable("CONFIG_SERIAL_8250"),
    Setting::Enable("CONFIG_SERIAL_8250_CONSOLE"),
    Setting::Enable("CONFIG_EFI"),
    Setting::Enable("CONFIG_EFI_STUB"),
    // Framebuffer console: UEFI machines lose VGA text mode, so the console must
    // be able to run on top of efifb/simpledrm (fbcon via DRM fbdev emulation).
    Setting::Enable("CONFIG_FB"),
    Setting::Enable("CONFIG_FB_EFI"),
    Setting::Enable("CONFIG_FB_VESA"),
    Setting::Enable("CONFIG_DRM"),
    Setting::Enable("CONFIG_DRM_SIMPLEDRM"),
    Setting::Enable("CONFIG_DRM_FBDEV_EMULATION"),
    Setting::Enable("CONFIG_FRAMEBUFFER_CONSOLE"),
    Setting::Enable("CONFIG_SYSFB_SIMPLEFB"),
    Setting::Enable("CONFIG_INPUT_EVDEV"),
    // AMDGPU is built as a module, not built-in: installed systems boot without
    // an initramfs, so probing must wait until /etc/kelp/rc has the root
    // filesystem (and /lib/firmware for the Polaris blobs) mounted and runs
    // modprobe amdgpu. Display Core (DC) provides the Polaris HDMI/DP modesetting
    // path. Intel and NVIDIA hardware drivers remain disabled. The paravirtual
    // QEMU/KVM display drivers are tiny and built in, so the X11 smoke test and
    // VMs get a real DRM card + modesetting even without AMD hardware.
    Setting::Module("CONFIG_DRM_AMDGPU"),
    Setting::Enable("CONFIG_DRM_AMD_DC"),
    Setting::Disable("CONFIG_DRM_I915"),
    Setting::Disable("CONFIG_DRM_NOUVEAU"),
    Setting::Enable("CONFIG_DRM_BOCHS"),
    Setting::Enable("CONFIG_DRM_VIRTIO_GPU"),
    Setting::Module("CONFIG_SND_HDA_INTEL"),
    Setting::Module("CONFIG_SND_USB_AUDIO"),
    // Built in, not modules: the live initramfs has no udev/modprobe, so the
    // console needs keyboard, USB host and disk drivers present at boot on real
    // hardware. (A module that is never loaded is the same as no driver.)
    Setting::Enable("CONFIG_HID"),
    Setting::Enable("CONFIG_HID_GENERIC"),
    Setting::Enable("CONFIG_USB_HID"),
    Setting::Enable("CONFIG_USB"),
    Setting::Enable("CONFIG_USB_XHCI_HCD"),
    Setting::Enable("CONFIG_USB_EHCI_HCD"),
    Setting::Enable("CONFIG_USB_OHCI_HCD"),
    Setting::Enable("CONFIG_USB_UHCI_HCD"),
    Setting::Enable("CONFIG_USB_STORAGE"),
    Setting::Enable("CONFIG_SERIO"),
    Setting::Enable("CONFIG_SERIO_I8042"),
    Setting::Enable("CONFIG_INPUT_KEYBOARD"),
    Setting::Enable("CONFIG_KEYBOARD_ATKBD"),
    // PS/2 touchpads are common on laptops and there is no udev to autoload the
    // module, so build psmouse and its touchpad protocol handlers in.
    Setting::Enable("CONFIG_MOUSE_PS2"),
    Setting::Enable("CONFIG_MOUSE_PS2_ALPS"),
    Setting::Enable("CONFIG_MOUSE_PS2_SYNAPTICS"),
    Setting::Enable("CONFIG_MOUSE_PS2_ELANTECH"),
    Setting::Enable("CONFIG_MOUSE_PS2_TRACKPOINT"),
    Setting::Enable("CONFIG_SATA_AHCI"),
    Setting::Enable("CONFIG_BLK_DEV_NVME"),

    // ---------------------------------------------------- networking & wireless
    Setting::Enable("CONFIG_NET"),
    Setting::Enable("CONFIG_INET"),
    Setting::Enable("CONFIG_PACKET"),
    Setting::Enable("CONFIG_UNIX"),
    // Make BBR + fq the compile-time defaults instead of only best-effort
    // runtime sysctls: the sysctl path is harmless when the options are
    // modules, but with no modprobe/udev in the live initramfs those modules
    // are never loaded. Built in here, with rc re-applying the same choices.
    Setting::Enable("CONFIG_TCP_CONG_ADVANCED"),
    Setting::Enable("CONFIG_TCP_CONG_BBR"),
    Setting::Enable("CONFIG_DEFAULT_BBR"),
    Setting::Enable("CONFIG_NET_SCHED"),
    Setting::Enable("CONFIG_NET_SCH_FQ"),
    Setting::Enable("CONFIG_NET_SCH_DEFAULT"),
    Setting::Enable("CONFIG_DEFAULT_FQ"),
    Setting::Module("CONFIG_CFG80211"),
    Setting::Module("CONFIG_MAC80211"),
    Setting::Enable("CONFIG_WLAN"),
    // Keep Intel PCIe adapters supported alongside the bundled RTL8822BU
    // USB adapter.
    Setting::Enable("CONFIG_WLAN_VENDOR_INTEL"),
    Setting::Module("CONFIG_IWLWIFI"),
    Setting::Module("CONFIG_IWLDVM"),
    Setting::Module("CONFIG_IWLMVM"),
    Setting::Module("CONFIG_IWLMLD"),
    // The live image targets the TP-Link Archer T3U Plus (RTL8822BU USB).
    // Keep the mainline rtw88 driver modular and load it after firmware is
    // available, so unrelated machines do not probe it during early boot.
    Setting::Enable("CONFIG_WLAN_VENDOR_REALTEK"),
    Setting::Module("CONFIG_RTW88_8822BU"),
    // Wired NIC drivers are built in: the live initramfs has no udev/modprobe,
    // so otherwise `udhcpc -i eth0` would find no interface on real hardware.
    Setting::Enable("CONFIG_VIRTIO_NET"),
    Setting::Enable("CONFIG_E1000"),
    Setting::Enable("CONFIG_E1000E"),
    Setting::Enable("CONFIG_IGB"),
    Setting::Enable("CONFIG_IGC"),
    Setting::Enable("CONFIG_R8169"),
    Setting::Enable("CONFIG_USB_RTL8152"),
    Setting::Enable("CONFIG_USB_USBNET"),
    Setting::Enable("CONFIG_USB_NET_AX8817X"),
    Setting::Enable("CONFIG_USB_NET_CDCETHER"),
    Setting::Enable("CONFIG_USB_NET_CDC_NCM"),
    Setting::Enable("CONFIG_USB_NET_RNDIS_HOST"),
    Setting::Enable("CONFIG_VIRTIO_PCI"),
    Setting::Enable("CONFIG_VIRTIO_BLK"),
    Setting::Enable("CONFIG_VIRTIO_CONSOLE"),

    // ------------------------------------------------------------- trim payload
    Setting::Disable("CONFIG_DEBUG_INFO"),
    Setting::Disable("CONFIG_DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT"),
    Setting::Disable("CONFIG_DEBUG_INFO_DWARF4"),
    Setting::Disable("CONFIG_DEBUG_INFO_DWARF5"),
    Setting::Disable("CONFIG_DEBUG_INFO_BTF"),
    Setting::Disable("CONFIG_DEBUG_KERNEL"),
    // Accounting/profiling hooks that x86_64 defconfig leaves enabled even
    // without DEBUG_KERNEL; nothing in Kelp consumes them, so drop their
    // scheduler and syscall-path work. NFS_V4 also selects KEYS, so removing NFS
    // finally lets the CONFIG_KEYS trim above take effect.
    Setting::Disable("CONFIG_SCHEDSTATS"),
    Setting::Disable("CONFIG_TASKSTATS"),
    Setting::Disable("CONFIG_TASK_DELAY_ACCT"),
    Setting::Disable("CONFIG_TASK_XACCT"),
    Setting::Disable("CONFIG_TASK_IO_ACCOUNTING"),
    Setting::Disable("CONFIG_BSD_PROCESS_ACCT"),
    Setting::Disable("CONFIG_PROFILING"),
    Setting::Disable("CONFIG_KEXEC"),
    Setting::Disable("CONFIG_KEXEC_FILE"),
    Setting::Disable("CONFIG_PSI"),
    Setting::Disable("CONFIG_CGROUP_DEBUG"),
    Setting::Disable("CONFIG_PM_DEBUG"),
    Setting::Disable("CONFIG_PM_TRACE_RTC"),
    // No NFS/9p mounts and no iptables/nftables tooling are packaged.
    Setting::Disable("CONFIG_NFS_FS"),
    Setting::Disable("CONFIG_ROOT_NFS"),
    Setting::Disable("CONFIG_NET_9P"),
    Setting::Disable("CONFIG_NET_9P_VIRTIO"),
    Setting::Disable("CONFIG_9P_FS"),
    Setting::Disable("CONFIG_NETFILTER"),
    // ALSA playback/capture does not need the MIDI sequencer, its dummy client,
    // the hrtimer timer backend or the HD-audio debug hwdep interface.
    Setting::Disable("CONFIG_SND_SEQUENCER"),
    Setting::Disable("CONFIG_SND_SEQ_DUMMY"),
    Setting::Disable("CONFIG_SND_HRTIMER"),
    Setting::Disable("CONFIG_SND_HDA_HWDEP"),
    Setting::Disable("CONFIG_FTRACE"),
    Setting::Disable("CONFIG_TRACING"),
    Setting::Disable("CONFIG_KPROBES"),
    Setting::Disable("CONFIG_UPROBES"),
    Setting::Disable("CONFIG_KCOV"),
    Setting::Disable("CONFIG_GDB_SCRIPTS"),
    Setting::Disable("CONFIG_KALLSYMS_ALL"),
    Setting::Disable("CONFIG_KEYS"),
    Setting::Disable("CONFIG_SECURITY_LOCKDOWN_LSM"),
    Setting::Disable("CONFIG_MODULE_SIG"),
    Setting::Disable("CONFIG_MODULE_SIG_ALL"),
    Setting::Disable("CONFIG_SYSTEM_TRUSTED_KEYRING"),
    Setting::Disable("CONFIG_SYSTEM_BLACKLIST_KEYRING"),
    Setting::Disable("CONFIG_SYSTEM_REVOCATION_LIST"),
    Setting::Disable("CONFIG_MAGIC_SYSRQ"),
    Setting::Disable("CONFIG_SUSPEND"),
    Setting::Disable("CONFIG_HIBERNATION"),
    Setting::Disable("CONFIG_BLK_DEV_DRM"),
    Setting::Disable("CONFIG_DRM_LEGACY"),
    Setting::Disable("CONFIG_WERROR"),
    Setting::SetString("CONFIG_SYSTEM_TRUSTED_KEYS", ""),
    Setting::SetString("CONFIG_SYSTEM_REVOCATION_KEYS", ""),
    Setting::SetString("CONFIG_LOCALVERSION", "-kelp"),
];

/// Apply a list of settings to the text of a `.config` file.
///
/// Existing `CONFIG_FOO=` values and `# CONFIG_FOO is not set` markers are
/// replaced in place so the file keeps its ordering, comments and blank
/// lines. Symbols not present yet are appended in command order, matching
/// `scripts/config`. The returned text always ends with a newline.
pub fn apply_settings(config: &str, settings: &[Setting]) -> String {
    let body = config.strip_suffix('\n').unwrap_or(config);
    let mut lines: Vec<String> = if config.is_empty() {
        Vec::new()
    } else {
        body.split('\n').map(str::to_owned).collect()
    };

    for setting in settings {
        let (symbol, replacement) = render(*setting);
        let mut replaced = false;
        for line in &mut lines {
            if matches_symbol(line, symbol) {
                *line = replacement.clone();
                replaced = true;
            }
        }
        if !replaced {
            lines.push(replacement);
        }
    }

    let mut out = lines.join("\n");
    if !out.is_empty() {
        out.push('\n');
    }
    out
}

fn matches_symbol(line: &str, symbol: &str) -> bool {
    if let Some(rest) = line.strip_prefix(symbol) {
        if rest.starts_with('=') {
            return true;
        }
    }
    if let Some(rest) = line.strip_prefix("# ") {
        if let Some(rest) = rest.strip_prefix(symbol) {
            if rest.starts_with(" is not set") {
                return true;
            }
        }
    }
    false
}

fn render(setting: Setting) -> (&'static str, String) {
    match setting {
        Setting::Enable(symbol) => (symbol, format!("{symbol}=y")),
        Setting::Disable(symbol) => (symbol, format!("# {symbol} is not set")),
        Setting::Module(symbol) => (symbol, format!("{symbol}=m")),
        Setting::SetValue(symbol, value) => (symbol, format!("{symbol}={value}")),
        Setting::SetString(symbol, value) => {
            (symbol, format!("{symbol}=\"{}\"", escape_string(value)))
        }
    }
}

fn escape_string(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for ch in value.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            _ => out.push(ch),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    //[test]
    fn applies_settings_in_order_and_appends_missing_symbols() {
        let config = "# upstream defconfig\nCONFIG_A=m\n# CONFIG_B is not set\nCONFIG_C=\"old\"\n\n# tail comment\n";
        let settings = [
            Setting::Enable("CONFIG_A"),
            Setting::Enable("CONFIG_B"),
            Setting::Disable("CONFIG_C"),
            Setting::Module("CONFIG_NEW_MODULE"),
            Setting::SetValue("CONFIG_NEW_VALUE", "2000000"),
            Setting::SetString("CONFIG_NEW_STRING", ""),
            Setting::SetString("CONFIG_QUOTED", "a\"b\\c"),
        ];
        let expected = "# upstream defconfig\nCONFIG_A=y\nCONFIG_B=y\n# CONFIG_C is not set\n\n# tail comment\nCONFIG_NEW_MODULE=m\nCONFIG_NEW_VALUE=2000000\nCONFIG_NEW_STRING=\"\"\nCONFIG_QUOTED=\"a\\\"b\\\\c\"\n";
        assert_eq!(apply_settings(config, &settings), expected);
    }

    //[test]
    fn replaces_disabled_markers_and_preserves_blank_lines() {
        let config = "\nCONFIG_FOO=m\n\n# CONFIG_BAR is not set\n";
        let settings = [Setting::Disable("CONFIG_FOO"), Setting::Enable("CONFIG_BAR")];
        assert_eq!(
            apply_settings(config, &settings),
            "\n# CONFIG_FOO is not set\n\nCONFIG_BAR=y\n"
        );
    }

    //[test]
    fn handles_empty_file_and_prefix_similar_names() {
        let settings = [Setting::Enable("CONFIG_HZ"), Setting::Disable("CONFIG_HZ_1000")];
        let config = "CONFIG_HZ_1000=y\n";
        assert_eq!(
            apply_settings(config, &settings),
            "# CONFIG_HZ_1000 is not set\nCONFIG_HZ=y\n"
        );
        assert_eq!(
            apply_settings("", &[Setting::Enable("CONFIG_ONLY")]),
            "CONFIG_ONLY=y\n"
        );
    }

    //[test]
    fn replaces_every_duplicate_line() {
        let config = "CONFIG_DUP=y\n# middle\nCONFIG_DUP=m\n";
        let out = apply_settings(config, &[Setting::Disable("CONFIG_DUP")]);
        assert_eq!(
            out,
            "# CONFIG_DUP is not set\n# middle\n# CONFIG_DUP is not set\n"
        );
    }

    //[test]
    fn option_set_has_valid_unique_symbols() {
        let mut names = HashSet::new();
        for setting in SETTINGS {
            let symbol = match setting {
                Setting::Enable(symbol)
                | Setting::Disable(symbol)
                | Setting::Module(symbol)
                | Setting::SetValue(symbol, _)
                | Setting::SetString(symbol, _) => symbol,
            };
            assert!(symbol.starts_with("CONFIG_"), "bad symbol: {symbol}");
            assert!(!symbol.contains('='), "bad symbol: {symbol}");
            assert!(names.insert(*symbol), "duplicate symbol: {symbol}");
        }
        assert_eq!(SETTINGS.len(), 263);
    }

    //[test]
    fn critical_options_are_present() {
        assert!(SETTINGS.contains(&Setting::Enable("CONFIG_SCHED_BORE")));
        assert!(SETTINGS.contains(&Setting::SetValue(
            "CONFIG_MIN_BASE_SLICE_NS",
            "2000000"
        )));
        assert!(SETTINGS.contains(&Setting::Enable("CONFIG_KERNEL_ZSTD")));
        assert!(SETTINGS.contains(&Setting::Module("CONFIG_DRM_AMDGPU")));
        assert!(SETTINGS.contains(&Setting::Enable("CONFIG_DRM_AMD_DC")));
        assert!(SETTINGS.contains(&Setting::Enable("CONFIG_NTSYNC")));
        assert!(SETTINGS.contains(&Setting::Module("CONFIG_IWLWIFI")));
        assert!(SETTINGS.contains(&Setting::Enable("CONFIG_WLAN_VENDOR_REALTEK")));
        assert!(SETTINGS.contains(&Setting::Module("CONFIG_RTW88_8822BU")));
        assert!(SETTINGS.contains(&Setting::Disable("CONFIG_SND_SEQUENCER")));
        assert!(SETTINGS.contains(&Setting::Disable("CONFIG_SND_HDA_HWDEP")));
        assert!(SETTINGS.contains(&Setting::Disable("CONFIG_X86_BUS_LOCK_DETECT")));
        assert!(SETTINGS.contains(&Setting::SetString("CONFIG_LOCALVERSION", "-kelp")));
    }
}
