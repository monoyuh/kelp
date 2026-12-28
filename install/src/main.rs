//! peregrine-install — install Peregrine Linux onto a disk.
//!
//! Run from the live ISO as root. Creates a GPT with an EFI System Partition
//! (FAT32), a 1 MiB BIOS boot partition for Limine, and an ext2 root
//! partition, copies the live root filesystem onto it, and installs Limine
//! for both UEFI and legacy BIOS boot. After installation the kernel mounts
//! the root partition directly (no initramfs is needed: AHCI, NVMe, USB
//! storage and ext4 are built into the kernel).

mod gpt;

use std::ffi::CString;
use std::fs::{self, File};
use std::io::{self, Seek, SeekFrom, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{FileTypeExt, PermissionsExt};
use std::os::unix::io::{AsRawFd, FromRawFd};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;

use gpt::{Layout, SECTOR};

const VERSION: &str = env!("CARGO_PKG_VERSION");
const BUSYBOX: &str = "/bin/busybox";
const LIMINE: &str = "/usr/bin/limine";

const BLKGETSIZE64: libc::c_ulong = 0x8008_1272;
const BLKRRPART: libc::c_ulong = 0x125f;

const USAGE: &str = "\
peregrine-install — install Peregrine Linux onto a disk

Usage: peregrine-install [OPTIONS] <DISK>

  <DISK>              whole block device to erase and install to (e.g. /dev/sda)
  -y, --yes           do not ask for confirmation
      --efi-size MiB  size of the EFI System Partition (default: 256, 64-4096)
      --hostname NAME hostname for the installed system (default: peregrine)
  -h, --help          show this help
  -V, --version       show version

The disk gets a GPT with three partitions:
  1. EFI System Partition (FAT32) — Limine UEFI loader, kernel and config
  2. BIOS boot partition (raw 1 MiB) — Limine BIOS stage 2
  3. Linux root (ext2) — the Peregrine filesystem

ALL DATA ON THE TARGET DISK IS DESTROYED.
";

struct Options {
    disk: PathBuf,
    yes: bool,
    efi_mib: u64,
    hostname: String,
}

fn main() {
    match run() {
        Ok(()) => {}
        Err(err) => {
            eprintln!("peregrine-install: error: {err}");
            std::process::exit(1);
        }
    }
}

fn run() -> Result<(), String> {
    let opts = parse_args()?;
    install(&opts)?;
    Ok(())
}

fn parse_args() -> Result<Options, String> {
    let mut args = std::env::args().skip(1);
    let mut disk: Option<PathBuf> = None;
    let mut yes = false;
    let mut efi_mib: u64 = 256;
    let mut hostname = String::from("peregrine");

    while let Some(arg) = args.next() {
        match arg.as_str() {
            "-h" | "--help" => {
                print!("{USAGE}");
                std::process::exit(0);
            }
            "-V" | "--version" => {
                println!("peregrine-install {VERSION}");
                std::process::exit(0);
            }
            "-y" | "--yes" => yes = true,
            "--efi-size" => {
                let v = args.next().ok_or("--efi-size needs a value in MiB")?;
                efi_mib = parse_efi_size(&v)?;
            }
            "--hostname" => {
                let v = args.next().ok_or("--hostname needs a value")?;
                hostname = v;
            }
            _ if arg.starts_with("--efi-size=") => {
                efi_mib = parse_efi_size(&arg["--efi-size=".len()..])?;
            }
            _ if arg.starts_with("--hostname=") => {
                hostname = arg["--hostname=".len()..].to_string();
            }
            _ if arg.starts_with('-') => {
                return Err(format!("unknown option '{arg}' (try --help)"));
            }
            _ => {
                if disk.is_some() {
                    return Err(format!("unexpected extra argument '{arg}' (try --help)"));
                }
                disk = Some(PathBuf::from(arg));
            }
        }
    }

    let disk = disk.ok_or("missing target disk (try --help)")?;
    validate_hostname(&hostname)?;
    Ok(Options {
        disk,
        yes,
        efi_mib,
        hostname,
    })
}

fn parse_efi_size(value: &str) -> Result<u64, String> {
    let mib: u64 = value
        .parse()
        .map_err(|_| format!("invalid --efi-size '{value}' (expected MiB)"))?;
    if !(64..=4096).contains(&mib) {
        return Err("--efi-size must be between 64 and 4096 MiB".into());
    }
    Ok(mib)
}

fn validate_hostname(name: &str) -> Result<(), String> {
    if name.is_empty() || name.len() > 63 {
        return Err("hostname must be 1-63 characters".into());
    }
    let bytes = name.as_bytes();
    if bytes.first() == Some(&b'-')
        || bytes.last() == Some(&b'-')
        || !bytes
            .iter()
            .all(|b| b.is_ascii_alphanumeric() || *b == b'-')
    {
        return Err("hostname may only contain letters, digits and '-'".into());
    }
    Ok(())
}

fn install(opts: &Options) -> Result<(), String> {
    if unsafe { libc::geteuid() } != 0 {
        return Err("must be run as root".into());
    }
    if !Path::new(BUSYBOX).exists() {
        return Err(format!("{BUSYBOX} not found"));
    }

    let disk_path = fs::canonicalize(&opts.disk)
        .map_err(|e| format!("cannot resolve {}: {e}", opts.disk.display()))?;
    let meta = fs::metadata(&disk_path)
        .map_err(|e| format!("cannot stat {}: {e}", disk_path.display()))?;
    if !meta.file_type().is_block_device() {
        return Err(format!(
            "{} is not a block device (pass the whole disk, e.g. /dev/sda)",
            disk_path.display()
        ));
    }
    let disk_name = disk_path
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or("target disk path has no name")?
        .to_string();
    if Path::new(&format!("/sys/class/block/{disk_name}/partition")).exists() {
        return Err(format!(
            "{} is a partition, not a whole disk (pass e.g. /dev/sda or /dev/nvme0n1)",
            disk_path.display()
        ));
    }
    let model = fs::read_to_string(format!("/sys/class/block/{disk_name}/device/model"))
        .map(|s| s.trim().to_string())
        .unwrap_or_default();

    // O_EXCL fails if the disk or any of its partitions is mounted or in use.
    let (mut disk_file, size_bytes) = open_disk_exclusive(&disk_path)?;
    let total_sectors = size_bytes / SECTOR;
    let mut urandom = File::open("/dev/urandom").map_err(|e| format!("cannot open /dev/urandom: {e}"))?;
    let layout = Layout::plan(total_sectors, opts.efi_mib, &mut urandom)?;

    let gib = size_bytes as f64 / (1024.0 * 1024.0 * 1024.0);
    let root_gib = layout.root.bytes() as f64 / (1024.0 * 1024.0 * 1024.0);
    println!("Target disk: {} ({:.1} GiB{})", disk_path.display(), gib,
        if model.is_empty() { String::new() } else { format!(", {model}") });
    println!(
        "Partitions: EFI {} MiB, BIOS boot 1 MiB, root {:.1} GiB (ext2)",
        opts.efi_mib, root_gib
    );
    println!("This will ERASE ALL DATA on {} and install Peregrine Linux.", disk_path.display());
    if !opts.yes {
        eprint!("Type 'yes' to continue: ");
        io::stderr().flush().ok();
        let mut answer = String::new();
        io::stdin()
            .read_line(&mut answer)
            .map_err(|e| format!("cannot read confirmation: {e}"))?;
        if answer.trim() != "yes" {
            return Err("aborted; the disk was not modified".into());
        }
    }

    eprintln!("peregrine-install: writing partition table");
    layout.write(&mut disk_file)?;
    // Limine's BIOS installer refuses a BIOS boot partition that still carries
    // a filesystem signature and uses the start of the partition, so clear it.
    zero_range(
        &mut disk_file,
        layout.bios_boot.first_lba * SECTOR,
        layout.bios_boot.bytes(),
    )?;
    disk_file.sync_all().map_err(|e| format!("sync failed: {e}"))?;

    // Ask the kernel to re-read the partition table, then drop our exclusive
    // handle so mkfs and mount can open the partitions.
    let reread = unsafe { libc::ioctl(disk_file.as_raw_fd(), BLKRRPART) };
    if reread != 0 {
        let err = io::Error::last_os_error();
        eprintln!("peregrine-install: warning: BLKRRPART failed: {err}; trying blockdev --rereadpt");
        drop(disk_file);
        let _ = run_busybox(&["blockdev", "--rereadpt", &disk_path.to_string_lossy()]);
    } else {
        drop(disk_file);
    }
    let _ = run_busybox(&["mdev", "-s"]);

    let esp_dev = partition_path(&disk_path, 1);
    let root_dev = partition_path(&disk_path, 3);
    wait_for_node(&esp_dev)?;
    wait_for_node(&root_dev)?;

    eprintln!("peregrine-install: formatting {} (FAT32) and {} (ext2)", esp_dev.display(), root_dev.display());
    run_busybox(&["mkfs.vfat", "-n", "PRGESP", &esp_dev.to_string_lossy()])?;
    run_busybox(&["mke2fs", "-F", "-L", "PEREGRINE", &root_dev.to_string_lossy()])?;

    let mountpoint = PathBuf::from(format!("/tmp/peregrine-install.{}", std::process::id()));
    fs::create_dir_all(&mountpoint).map_err(|e| format!("cannot create {}: {e}", mountpoint.display()))?;
    let boot_mount = mountpoint.join("boot");
    let root_uuid = layout.root.unique_guid.to_canonical();
    let esp_uuid = layout.esp.unique_guid.to_canonical();
    let result = (|| -> Result<(), String> {
        mount(&root_dev, &mountpoint, "ext2")?;
        fs::create_dir_all(&boot_mount).map_err(|e| format!("cannot create /boot mountpoint: {e}"))?;
        mount(&esp_dev, &boot_mount, "vfat")?;

        eprintln!("peregrine-install: copying the root filesystem");
        copy_rootfs(&mountpoint)?;

        // Boot files live on the EFI System Partition, which is mounted at
        // /boot in the installed system.
        let efi_dir = boot_mount.join("EFI/BOOT");
        fs::create_dir_all(&efi_dir).map_err(|e| format!("cannot create EFI directory: {e}"))?;
        copy_file(
            Path::new("/usr/share/limine/BOOTX64.EFI"),
            &efi_dir.join("BOOTX64.EFI"),
        )?;
        copy_file(
            Path::new("/boot/vmlinuz-linux"),
            &boot_mount.join("vmlinuz-linux"),
        )?;
        // Limine's BIOS stage looks for limine-bios.sys next to limine.conf
        // on a supported filesystem partition (the ESP here).
        copy_file(
            Path::new("/usr/share/limine/limine-bios.sys"),
            &boot_mount.join("limine-bios.sys"),
        )?;

        write_system_file(&boot_mount.join("limine.conf"), &limine_conf(&root_uuid))?;
        write_system_file(&mountpoint.join("etc/fstab"), &fstab(&root_uuid, &esp_uuid))?;
        write_system_file(
            &mountpoint.join("etc/hostname"),
            &format!("{}\n", opts.hostname),
        )?;
        Ok(())
    })();

    unsafe { libc::sync() };
    // Always try to unmount, even if a step above failed, so the user's disk
    // is not left mounted.
    let _ = umount(&boot_mount);
    let _ = umount(&mountpoint);
    let _ = fs::remove_dir(&mountpoint);
    result?;

    // Limine writes its BIOS stage 1/2 into the raw BIOS boot partition. The
    // host tool embeds the stage 2 image.
    eprintln!("peregrine-install: installing Limine for BIOS boot");
    let out = Command::new(LIMINE)
        .args(["bios-install", "--quiet"])
        .arg(&disk_path)
        .output()
        .map_err(|e| format!("cannot run {LIMINE}: {e}"))?;
    if !out.status.success() {
        let mut msg = String::from_utf8_lossy(&out.stderr).trim().to_string();
        if msg.is_empty() {
            msg = String::from_utf8_lossy(&out.stdout).trim().to_string();
        }
        return Err(format!("limine bios-install failed: {msg}"));
    }
    unsafe { libc::sync() };

    println!("Installed Peregrine Linux to {}", disk_path.display());
    println!("  root PARTUUID: {root_uuid}");
    println!("  UEFI and legacy BIOS boot are both installed (Limine).");
    println!("Remove the installation media and reboot.");
    Ok(())
}

fn open_disk_exclusive(path: &Path) -> Result<(File, u64), String> {
    let cpath = CString::new(path.as_os_str().as_bytes()).map_err(|_| "invalid disk path")?;
    let fd = unsafe {
        libc::open(
            cpath.as_ptr(),
            libc::O_RDWR | libc::O_CLOEXEC | libc::O_EXCL,
        )
    };
    if fd < 0 {
        let err = io::Error::last_os_error();
        return Err(match err.raw_os_error() {
            Some(libc::EBUSY) => format!(
                "{} is in use (a partition is mounted or the disk is held open)",
                path.display()
            ),
            Some(libc::EACCES) | Some(libc::EPERM) => {
                format!("cannot open {} for writing: permission denied", path.display())
            }
            _ => format!("cannot open {}: {err}", path.display()),
        });
    }
    let mut size: u64 = 0;
    let rc = unsafe { libc::ioctl(fd, BLKGETSIZE64, &mut size as *mut u64) };
    if rc != 0 {
        let err = io::Error::last_os_error();
        unsafe { libc::close(fd) };
        return Err(format!("cannot determine size of {}: {err}", path.display()));
    }
    let file = unsafe { File::from_raw_fd(fd) };
    Ok((file, size))
}

fn zero_range(file: &mut File, offset: u64, len: u64) -> Result<(), String> {
    file.seek(SeekFrom::Start(offset))
        .map_err(|e| format!("seek failed: {e}"))?;
    let zeros = vec![0u8; 64 * 1024];
    let mut remaining = len;
    while remaining > 0 {
        let n = remaining.min(zeros.len() as u64) as usize;
        file.write_all(&zeros[..n])
            .map_err(|e| format!("zeroing BIOS boot partition failed: {e}"))?;
        remaining -= n as u64;
    }
    Ok(())
}

fn partition_path(disk: &Path, number: u32) -> PathBuf {
    let name = disk
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("disk");
    let sep = if name.as_bytes().last().is_some_and(|b| b.is_ascii_digit()) {
        "p"
    } else {
        ""
    };
    disk.with_file_name(format!("{name}{sep}{number}"))
}

fn wait_for_node(path: &Path) -> Result<(), String> {
    for _ in 0..50 {
        if path.exists() {
            return Ok(());
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    Err(format!(
        "partition device {} did not appear after re-reading the partition table",
        path.display()
    ))
}

fn run_busybox(args: &[&str]) -> Result<String, String> {
    let out = Command::new(BUSYBOX)
        .args(args)
        .output()
        .map_err(|e| format!("cannot run busybox {}: {e}", args.join(" ")))?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr);
        let stdout = String::from_utf8_lossy(&out.stdout);
        return Err(format!(
            "busybox {} failed: {}{}",
            args.join(" "),
            stderr.trim(),
            stdout.trim()
        ));
    }
    Ok(String::from_utf8_lossy(&out.stdout).into_owned())
}

fn mount(source: &Path, target: &Path, fstype: &str) -> Result<(), String> {
    let src = CString::new(source.as_os_str().as_bytes()).map_err(|_| "invalid mount source")?;
    let tgt = CString::new(target.as_os_str().as_bytes()).map_err(|_| "invalid mount target")?;
    let fs = CString::new(fstype).map_err(|_| "invalid filesystem type")?;
    let rc = unsafe {
        libc::mount(
            src.as_ptr(),
            tgt.as_ptr(),
            fs.as_ptr(),
            0,
            std::ptr::null(),
        )
    };
    if rc != 0 {
        return Err(format!(
            "cannot mount {} on {}: {}",
            source.display(),
            target.display(),
            io::Error::last_os_error()
        ));
    }
    Ok(())
}

fn umount(target: &Path) -> Result<(), String> {
    let tgt = CString::new(target.as_os_str().as_bytes()).map_err(|_| "invalid mount target")?;
    let mut last_err = io::Error::from_raw_os_error(0);
    for _ in 0..20 {
        let rc = unsafe { libc::umount(tgt.as_ptr()) };
        if rc == 0 {
            return Ok(());
        }
        last_err = io::Error::last_os_error();
        if last_err.raw_os_error() == Some(libc::EINVAL) {
            // Not mounted.
            return Ok(());
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    Err(format!(
        "cannot unmount {}: {last_err}",
        target.display()
    ))
}

fn copy_rootfs(dest: &Path) -> Result<(), String> {
    // Pseudo filesystems and mountpoints are recreated empty; /boot is the
    // mounted EFI System Partition.
    const EXCLUDED: &[&str] = &[
        "proc", "sys", "dev", "run", "tmp", "mnt", "media", "boot", "lost+found",
    ];
    let dest_str = dest.to_str().ok_or("non-UTF-8 mountpoint path")?;
    let mut entries: Vec<_> = fs::read_dir("/")
        .map_err(|e| format!("cannot read /: {e}"))?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("cannot read /: {e}"))?;
    entries.sort_by_key(|entry| entry.file_name());
    for entry in entries {
        let name_os = entry.file_name();
        let name = name_os.to_string_lossy();
        if EXCLUDED.contains(&name.as_ref()) {
            continue;
        }
        let src = entry.path();
        let src_str = src.to_str().ok_or("non-UTF-8 path in /")?;
        run_busybox(&["cp", "-a", src_str, dest_str])?;
    }
    for dir in ["proc", "sys", "dev", "run", "tmp", "mnt", "media"] {
        fs::create_dir_all(dest.join(dir))
            .map_err(|e| format!("cannot create /{dir}: {e}"))?;
    }
    let set_mode = |path: &str, mode: u32| -> Result<(), String> {
        fs::set_permissions(dest.join(path), fs::Permissions::from_mode(mode))
            .map_err(|e| format!("cannot chmod /{path}: {e}"))
    };
    set_mode("tmp", 0o1777)?;
    set_mode("run", 0o755)?;
    set_mode("dev", 0o755)?;
    set_mode("proc", 0o555)?;
    set_mode("sys", 0o555)?;
    Ok(())
}

fn copy_file(src: &Path, dest: &Path) -> Result<(), String> {
    fs::copy(src, dest)
        .map_err(|e| format!("cannot copy {} to {}: {e}", src.display(), dest.display()))?;
    fs::set_permissions(dest, fs::Permissions::from_mode(0o644))
        .map_err(|e| format!("cannot chmod {}: {e}", dest.display()))?;
    Ok(())
}

fn write_system_file(path: &Path, content: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
    }
    let mut file = File::create(path)
        .map_err(|e| format!("cannot create {}: {e}", path.display()))?;
    file.write_all(content.as_bytes())
        .map_err(|e| format!("cannot write {}: {e}", path.display()))?;
    file.sync_all()
        .map_err(|e| format!("cannot sync {}: {e}", path.display()))?;
    fs::set_permissions(path, fs::Permissions::from_mode(0o644))
        .map_err(|e| format!("cannot chmod {}: {e}", path.display()))?;
    Ok(())
}

fn fstab(root_uuid: &str, esp_uuid: &str) -> String {
    format!(
        "# /etc/fstab - generated by peregrine-install\n\
         # <file system>                              <mount point>  <type>  <options>                 <dump>  <pass>\n\
         PARTUUID={root_uuid}  /      ext2  rw,relatime               0  1\n\
         PARTUUID={esp_uuid}   /boot  vfat  rw,relatime,fmask=0022,dmask=0022  0  2\n"
    )
}

fn limine_conf(root_uuid: &str) -> String {
    format!(
        "# Peregrine Linux — installed system, generated by peregrine-install\n\
         timeout: 3\n\
         default_entry: 1\n\
         serial: yes\n\
         serial_baudrate: 115200\n\
         \n\
         /Peregrine Linux\n\
         \x20   protocol: linux\n\
         \x20   kernel_path: boot():/vmlinuz-linux\n\
         \x20   cmdline: root=PARTUUID={root_uuid} rw rootwait init=/sbin/init console=tty0 console=ttyS0,115200 preempt=full loglevel=4\n\
         \n\
         /Peregrine Linux (verbose)\n\
         \x20   protocol: linux\n\
         \x20   kernel_path: boot():/vmlinuz-linux\n\
         \x20   cmdline: root=PARTUUID={root_uuid} rw rootwait init=/sbin/init console=tty0 console=ttyS0,115200 preempt=full loglevel=7\n"
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn partition_names_follow_linux_conventions() {
        assert_eq!(partition_path(Path::new("/dev/sda"), 1), Path::new("/dev/sda1"));
        assert_eq!(partition_path(Path::new("/dev/vda"), 3), Path::new("/dev/vda3"));
        assert_eq!(
            partition_path(Path::new("/dev/nvme0n1"), 2),
            Path::new("/dev/nvme0n1p2")
        );
        assert_eq!(
            partition_path(Path::new("/dev/mmcblk0"), 1),
            Path::new("/dev/mmcblk0p1")
        );
    }

    #[test]
    fn hostname_validation() {
        assert!(validate_hostname("peregrine").is_ok());
        assert!(validate_hostname("my-host-01").is_ok());
        assert!(validate_hostname("").is_err());
        assert!(validate_hostname("-bad").is_err());
        assert!(validate_hostname("bad-").is_err());
        assert!(validate_hostname("no spaces").is_err());
        assert!(validate_hostname(&"a".repeat(64)).is_err());
    }

    #[test]
    fn fstab_uses_partuuids() {
        let f = fstab("11111111-2222-3333-4444-555555555555", "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee");
        assert!(f.contains("PARTUUID=11111111-2222-3333-4444-555555555555  /      ext2"));
        assert!(f.contains("PARTUUID=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee   /boot  vfat"));
    }

    #[test]
    fn limine_conf_boots_installed_root_without_initramfs() {
        let c = limine_conf("11111111-2222-3333-4444-555555555555");
        assert!(c.contains("kernel_path: boot():/vmlinuz-linux"));
        assert!(c.contains("root=PARTUUID=11111111-2222-3333-4444-555555555555"));
        assert!(c.contains("init=/sbin/init"));
        assert!(!c.contains("module_path"));
        assert_eq!(c.matches("protocol: linux").count(), 2);
    }
}
