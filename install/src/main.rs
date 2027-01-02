//! kelp-install — install Kelp Linux onto a disk.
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
use std::process::{Command, Stdio};
use std::time::Duration;

use gpt::{Layout, SECTOR};

const VERSION: &str = env!("CARGO_PKG_VERSION");
const BUSYBOX: &str = "/bin/busybox";
const LIMINE: &str = "/usr/bin/limine";

const BLKGETSIZE64: libc::c_ulong = 0x8008_1272;
const BLKRRPART: libc::c_ulong = 0x125f;

const USAGE: &str = "\
kelp-install — install Kelp Linux onto a disk

Usage: kelp-install [OPTIONS] [<DISK>]

  <DISK>                    whole block device to erase and install to
                            (e.g. /dev/sda), or set disk= in --config
  -y, --yes                 do not ask for confirmation
      --efi-size MiB        EFI System Partition size (default: 256, 64-4096)
      --hostname NAME       hostname for the installed system (default: kelp)
      --root-password PW    set the root password (SHA-512 crypt) and require
                            login on the console; use '-' to read one line from
                            standard input
      --user NAME           create a normal user (UID 1000) with home /home/NAME;
                            requires --root-password and --user-password
      --user-password PW    password for --user ('-' reads from stdin)
      --config FILE         read defaults from a key=value file: disk, hostname,
                            efi_size, root_password, user, user_password, yes
  -h, --help                show this help
  -V, --version             show version

Command-line options override values from --config.

The disk gets a GPT with three partitions:
  1. EFI System Partition (FAT32) — Limine UEFI loader, kernel and config
  2. BIOS boot partition (raw 1 MiB) — Limine BIOS stage 2
  3. Linux root (ext2) — the Kelp filesystem

ALL DATA ON THE TARGET DISK IS DESTROYED.
";

#[derive(Debug, Clone, Default, PartialEq, Eq)]
struct RawOptions {
    disk: Option<PathBuf>,
    yes: Option<bool>,
    efi_mib: Option<u64>,
    hostname: Option<String>,
    root_password: Option<String>,
    user: Option<String>,
    user_password: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct Options {
    disk: PathBuf,
    yes: bool,
    efi_mib: u64,
    hostname: String,
    root_password: Option<String>,
    user: Option<String>,
    user_password: Option<String>,
}

fn main() {
    match run() {
        Ok(()) => {}
        Err(err) => {
            eprintln!("kelp-install: error: {err}");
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
    let mut cli = RawOptions::default();
    let mut config_path: Option<PathBuf> = None;

    while let Some(arg) = args.next() {
        match arg.as_str() {
            "-h" | "--help" => {
                print!("{USAGE}");
                std::process::exit(0);
            }
            "-V" | "--version" => {
                println!("kelp-install {VERSION}");
                std::process::exit(0);
            }
            "-y" | "--yes" => cli.yes = Some(true),
            "--efi-size" => {
                let v = args.next().ok_or("--efi-size needs a value in MiB")?;
                cli.efi_mib = Some(parse_efi_size(&v)?);
            }
            "--hostname" => {
                cli.hostname = Some(args.next().ok_or("--hostname needs a value")?);
            }
            "--root-password" => {
                cli.root_password = Some(args.next().ok_or("--root-password needs a value")?);
            }
            "--user" => {
                cli.user = Some(args.next().ok_or("--user needs a value")?);
            }
            "--user-password" => {
                cli.user_password =
                    Some(args.next().ok_or("--user-password needs a value")?);
            }
            "--config" => {
                config_path = Some(PathBuf::from(
                    args.next().ok_or("--config needs a file path")?,
                ));
            }
            _ if arg.starts_with("--efi-size=") => {
                cli.efi_mib = Some(parse_efi_size(&arg["--efi-size=".len()..])?);
            }
            _ if arg.starts_with("--hostname=") => {
                cli.hostname = Some(arg["--hostname=".len()..].to_string());
            }
            _ if arg.starts_with("--root-password=") => {
                cli.root_password = Some(arg["--root-password=".len()..].to_string());
            }
            _ if arg.starts_with("--user=") => {
                cli.user = Some(arg["--user=".len()..].to_string());
            }
            _ if arg.starts_with("--user-password=") => {
                cli.user_password = Some(arg["--user-password=".len()..].to_string());
            }
            _ if arg.starts_with("--config=") => {
                config_path = Some(PathBuf::from(&arg["--config=".len()..]));
            }
            _ if arg.starts_with('-') => {
                return Err(format!("unknown option '{arg}' (try --help)"));
            }
            _ => {
                if cli.disk.is_some() {
                    return Err(format!("unexpected extra argument '{arg}' (try --help)"));
                }
                cli.disk = Some(PathBuf::from(arg));
            }
        }
    }

    let file = match &config_path {
        Some(path) => {
            let text = fs::read_to_string(path)
                .map_err(|e| format!("cannot read config {}: {e}", path.display()))?;
            parse_config_text(&text)?
        }
        None => RawOptions::default(),
    };
    // Command-line flags override values from the config file.
    let mut raw = RawOptions {
        disk: cli.disk.or(file.disk),
        yes: cli.yes.or(file.yes),
        efi_mib: cli.efi_mib.or(file.efi_mib),
        hostname: cli.hostname.or(file.hostname),
        root_password: cli.root_password.or(file.root_password),
        user: cli.user.or(file.user),
        user_password: cli.user_password.or(file.user_password),
    };

    let disk = raw.disk.take().ok_or("missing target disk (try --help)")?;
    let hostname = raw.hostname.take().unwrap_or_else(|| "kelp".into());
    validate_hostname(&hostname)?;
    let efi_mib = raw.efi_mib.unwrap_or(256);
    if !(64..=4096).contains(&efi_mib) {
        return Err("efi_size must be between 64 and 4096 MiB".into());
    }

    let mut stdin_used = false;
    let root_password = resolve_password(
        raw.root_password.take(),
        "root password",
        &mut stdin_used,
    )?;
    let user_password = resolve_password(
        raw.user_password.take(),
        "user password",
        &mut stdin_used,
    )?;
    let user = raw.user.take();
    if let Some(name) = &user {
        validate_user(name)?;
        if root_password.is_none() {
            return Err("--user requires --root-password (the root account must be usable)".into());
        }
        if user_password.is_none() {
            return Err("--user requires --user-password".into());
        }
    } else if user_password.is_some() {
        return Err("--user-password requires --user".into());
    }

    Ok(Options {
        disk,
        yes: raw.yes.unwrap_or(false),
        efi_mib,
        hostname,
        root_password,
        user,
        user_password,
    })
}

/// Parse a `key=value` installer config file. Lines starting with `#` and
/// blank lines are ignored; comments must be on their own line so passwords
/// can contain `#`. Surrounding whitespace is ignored for unquoted values;
/// single-quoted values are literal, while double-quoted values decode `\\`
/// and `\"` escapes so any password can round-trip (the GUI installer writes
/// passwords as escaped double-quoted values).
fn parse_config_text(text: &str) -> Result<RawOptions, String> {
    let mut out = RawOptions::default();
    for (idx, line) in text.lines().enumerate() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let (key, value) = line
            .split_once('=')
            .ok_or_else(|| format!("config line {}: expected key=value", idx + 1))?;
        let key = key.trim();
        let value = parse_config_value(value);
        match key {
            "disk" => out.disk = Some(PathBuf::from(&value)),
            "hostname" => out.hostname = Some(value),
            "efi_size" => out.efi_mib = Some(parse_efi_size(&value)?),
            "root_password" => out.root_password = Some(value),
            "user" => out.user = Some(value),
            "user_password" => out.user_password = Some(value),
            "yes" => out.yes = Some(parse_bool(&value)?),
            _ => return Err(format!("config line {}: unknown key '{key}'", idx + 1)),
        }
    }
    Ok(out)
}

fn parse_config_value(raw: &str) -> String {
    let value = raw.trim();
    if value.len() >= 2 && value.starts_with('"') && value.ends_with('"') {
        let inner = &value[1..value.len() - 1];
        let mut out = String::with_capacity(inner.len());
        let mut chars = inner.chars();
        while let Some(c) = chars.next() {
            if c == '\\' {
                match chars.next() {
                    Some('\\') => out.push('\\'),
                    Some('"') => out.push('"'),
                    Some(other) => {
                        out.push('\\');
                        out.push(other);
                    }
                    None => out.push('\\'),
                }
            } else {
                out.push(c);
            }
        }
        out
    } else if value.len() >= 2 && value.starts_with('\'') && value.ends_with('\'') {
        value[1..value.len() - 1].to_string()
    } else {
        value.to_string()
    }
}

fn parse_bool(value: &str) -> Result<bool, String> {
    match value.to_ascii_lowercase().as_str() {
        "1" | "true" | "yes" | "on" => Ok(true),
        "0" | "false" | "no" | "off" => Ok(false),
        _ => Err(format!("invalid boolean '{value}' (use true/false)")),
    }
}

fn resolve_password(
    value: Option<String>,
    label: &str,
    stdin_used: &mut bool,
) -> Result<Option<String>, String> {
    let Some(mut value) = value else {
        return Ok(None);
    };
    if value == "-" {
        if *stdin_used {
            return Err(format!("{label}: '-' can only be read once from stdin"));
        }
        *stdin_used = true;
        let mut line = String::new();
        io::stdin()
            .read_line(&mut line)
            .map_err(|e| format!("cannot read {label} from stdin: {e}"))?;
        if line.ends_with('\n') {
            line.pop();
            if line.ends_with('\r') {
                line.pop();
            }
        }
        value = line;
    }
    if value.is_empty() {
        return Err(format!("{label} must not be empty"));
    }
    if value.contains('\n') || value.contains('\r') || value.contains('\0') {
        return Err(format!("{label} contains an invalid character"));
    }
    Ok(Some(value))
}

fn validate_user(name: &str) -> Result<(), String> {
    if name.is_empty() || name.len() > 31 {
        return Err("username must be 1-31 characters".into());
    }
    if matches!(name, "root" | "nobody" | "daemon" | "bin" | "sys") {
        return Err(format!("username '{name}' is reserved"));
    }
    let mut chars = name.chars();
    let first = chars.next().unwrap();
    if !(first.is_ascii_lowercase() || first == '_') {
        return Err("username must start with a lowercase letter or '_'".into());
    }
    if !chars.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_' || c == '-') {
        return Err("username may only contain lowercase letters, digits, '_' and '-'".into());
    }
    Ok(())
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

/// The installer must never write to these disks. The check is by resolved
/// kernel block-device name so a symlink pointing at them is refused too.
fn is_protected_disk(name: &str) -> bool {
    matches!(name, "sdb" | "sdc")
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
    if is_protected_disk(&disk_name) {
        return Err(format!(
            "refusing to touch protected disk {}: /dev/sdb and /dev/sdc are never installer targets",
            disk_path.display()
        ));
    }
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
    println!("This will ERASE ALL DATA on {} and install Kelp Linux.", disk_path.display());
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

    eprintln!("kelp-install: writing partition table");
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
        eprintln!("kelp-install: warning: BLKRRPART failed: {err}; trying blockdev --rereadpt");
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

    eprintln!("kelp-install: formatting {} (FAT32) and {} (ext2)", esp_dev.display(), root_dev.display());
    run_busybox(&["mkfs.vfat", "-n", "KELPESP", &esp_dev.to_string_lossy()])?;
    run_busybox(&["mke2fs", "-F", "-L", "KELP", &root_dev.to_string_lossy()])?;

    let mountpoint = PathBuf::from(format!("/tmp/kelp-install.{}", std::process::id()));
    fs::create_dir_all(&mountpoint).map_err(|e| format!("cannot create {}: {e}", mountpoint.display()))?;
    let boot_mount = mountpoint.join("boot");
    let root_uuid = layout.root.unique_guid.to_canonical();
    let esp_uuid = layout.esp.unique_guid.to_canonical();
    let result = (|| -> Result<(), String> {
        mount(&root_dev, &mountpoint, "ext2")?;
        fs::create_dir_all(&boot_mount).map_err(|e| format!("cannot create /boot mountpoint: {e}"))?;
        mount(&esp_dev, &boot_mount, "vfat")?;

        eprintln!("kelp-install: copying the root filesystem");
        copy_rootfs(&mountpoint)?;
        if opts.root_password.is_some() {
            configure_accounts(&mountpoint, opts)?;
        }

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

        write_system_file(&boot_mount.join("limine.conf"), &limine_conf(&root_uuid), 0o644)?;
        write_system_file(
            &mountpoint.join("etc/fstab"),
            &fstab(&root_uuid, &esp_uuid),
            0o644,
        )?;
        write_system_file(
            &mountpoint.join("etc/hostname"),
            &format!("{}\n", opts.hostname),
            0o644,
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
    eprintln!("kelp-install: installing Limine for BIOS boot");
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

    println!("Installed Kelp Linux to {}", disk_path.display());
    println!("  root PARTUUID: {root_uuid}");
    println!("  UEFI and legacy BIOS boot are both installed (Limine).");
    if opts.root_password.is_some() {
        match &opts.user {
            Some(user) => println!("  accounts: root password set; user '{user}' created; console login enabled"),
            None => println!("  accounts: root password set; console login enabled"),
        }
    } else {
        println!("  accounts: passwordless root console (use --root-password to enable login)");
    }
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

fn write_system_file(path: &Path, content: &str, mode: u32) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
    }
    let mut file = File::create(path)
        .map_err(|e| format!("cannot create {}: {e}", path.display()))?;
    file.write_all(content.as_bytes())
        .map_err(|e| format!("cannot write {}: {e}", path.display()))?;
    file.sync_all()
        .map_err(|e| format!("cannot sync {}: {e}", path.display()))?;
    fs::set_permissions(path, fs::Permissions::from_mode(mode))
        .map_err(|e| format!("cannot chmod {}: {e}", path.display()))?;
    Ok(())
}

/// Hash a password with SHA-512 crypt using BusyBox's cryptpw. The password
/// is passed on stdin so it never appears in the process list.
fn crypt_sha512(password: &str) -> Result<String, String> {
    let mut child = Command::new(BUSYBOX)
        .args(["cryptpw", "-m", "sha512"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("cannot run busybox cryptpw: {e}"))?;
    {
        let stdin = child.stdin.as_mut().ok_or("cannot open cryptpw stdin")?;
        stdin
            .write_all(password.as_bytes())
            .and_then(|_| stdin.write_all(b"\n"))
            .map_err(|e| format!("cannot send password to cryptpw: {e}"))?;
    }
    let out = child
        .wait_with_output()
        .map_err(|e| format!("waiting for cryptpw failed: {e}"))?;
    if !out.status.success() {
        return Err(format!(
            "busybox cryptpw failed: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ));
    }
    let hash = String::from_utf8_lossy(&out.stdout).trim().to_string();
    if !hash.starts_with("$6$") || hash.len() < 20 {
        return Err(format!("cryptpw returned an unexpected hash: {hash:?}"));
    }
    Ok(hash)
}

fn update_shadow(existing: &str, root_hash: &str, user: Option<(&str, &str)>) -> String {
    let root_line = format!("root:{root_hash}:20000:0:99999:7:::");
    let mut lines = Vec::new();
    let mut replaced_root = false;
    for line in existing.lines() {
        if line.starts_with("root:") {
            if !replaced_root {
                lines.push(root_line.clone());
                replaced_root = true;
            }
            continue;
        }
        if let Some((name, _)) = user {
            if line.starts_with(&format!("{name}:")) {
                continue;
            }
        }
        lines.push(line.to_string());
    }
    if !replaced_root {
        lines.insert(0, root_line);
    }
    if let Some((name, hash)) = user {
        lines.push(format!("{name}:{hash}:20000:0:99999:7:::"));
    }
    let mut out = lines.join("\n");
    out.push('\n');
    out
}

fn append_line_if_missing(text: &mut String, prefix: &str, line: &str) {
    if !text.lines().any(|l| l.starts_with(prefix)) {
        if !text.is_empty() && !text.ends_with('\n') {
            text.push('\n');
        }
        text.push_str(line);
        text.push('\n');
    }
}

fn login_services_toml() -> String {
    r#"# Services supervised by kelp-init (PID 1), installed with console login.
#
# Each service is a program with arguments; it is respawned when it exits,
# with backoff if it keeps crashing. getty asks for a username and password
# via /bin/login.

[[service]]
name = "tty1"
exec = ["/sbin/getty", "38400", "tty1", "linux"]

[[service]]
name = "ttyS0"
exec = ["/bin/sh", "-c", "[ -c /dev/ttyS0 ] && exec /sbin/getty 115200 ttyS0 vt100"]
respawn = false

# Network manager: hotplug DHCP and optional Wi-Fi supervision.
[[service]]
name = "network"
exec = ["/usr/bin/kelp-netd"]

# devtmpfs nodes are root-only without udev; relax DRM/VT/input/ALSA nodes
# for the desktop user, including devices that appear after rc finishes.
[[service]]
name = "dev-perms"
exec = ["/bin/sh", "/etc/kelp/dev-perms.sh"]
"#
    .to_string()
}

fn chown_path(path: &Path, uid: u32, gid: u32) -> Result<(), String> {
    let cpath =
        CString::new(path.as_os_str().as_bytes()).map_err(|_| "invalid path for chown")?;
    let rc = unsafe { libc::chown(cpath.as_ptr(), uid, gid) };
    if rc != 0 {
        return Err(format!(
            "cannot chown {}: {}",
            path.display(),
            io::Error::last_os_error()
        ));
    }
    Ok(())
}

fn chown_tree(path: &Path, uid: u32, gid: u32) -> Result<(), String> {
    let meta = fs::symlink_metadata(path)
        .map_err(|e| format!("cannot stat {}: {e}", path.display()))?;
    if meta.file_type().is_dir() {
        let entries = fs::read_dir(path)
            .map_err(|e| format!("cannot read {}: {e}", path.display()))?;
        for entry in entries {
            let entry = entry.map_err(|e| format!("cannot read {}: {e}", path.display()))?;
            chown_tree(&entry.path(), uid, gid)?;
        }
    }
    chown_path(path, uid, gid)
}

/// Copy a skeleton entry into a new home, preserving directory structure and
/// permission bits (notably the executable Kelp WM startup script and hidden
/// `.icewm`/`.config` directories). Symlinks and special files are skipped.
fn copy_skel_tree(src: &Path, dest: &Path) -> Result<(), String> {
    let meta = fs::symlink_metadata(src)
        .map_err(|e| format!("cannot stat {}: {e}", src.display()))?;
    let file_type = meta.file_type();
    if file_type.is_dir() {
        fs::create_dir_all(dest)
            .map_err(|e| format!("cannot create {}: {e}", dest.display()))?;
        let mode = meta.permissions().mode() & 0o777;
        fs::set_permissions(dest, fs::Permissions::from_mode(mode))
            .map_err(|e| format!("cannot chmod {}: {e}", dest.display()))?;
        let mut entries: Vec<_> = fs::read_dir(src)
            .map_err(|e| format!("cannot read {}: {e}", src.display()))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("cannot read {}: {e}", src.display()))?;
        entries.sort_by_key(|entry| entry.file_name());
        for entry in entries {
            copy_skel_tree(&entry.path(), &dest.join(entry.file_name()))?;
        }
    } else if file_type.is_file() {
        fs::copy(src, dest)
            .map_err(|e| format!("cannot copy {} to {}: {e}", src.display(), dest.display()))?;
        let mode = meta.permissions().mode() & 0o777;
        fs::set_permissions(dest, fs::Permissions::from_mode(mode))
            .map_err(|e| format!("cannot chmod {}: {e}", dest.display()))?;
    }
    Ok(())
}

const FIRST_USER_UID: u32 = 1000;

fn configure_accounts(root: &Path, opts: &Options) -> Result<(), String> {
    let root_password = opts
        .root_password
        .as_deref()
        .ok_or("internal error: root password missing")?;
    let root_hash = crypt_sha512(root_password)?;
    let user_hash = match (&opts.user, &opts.user_password) {
        (Some(_), Some(pw)) => Some(crypt_sha512(pw)?),
        _ => None,
    };

    let passwd_path = root.join("etc/passwd");
    let group_path = root.join("etc/group");
    let shadow_path = root.join("etc/shadow");
    let mut passwd = fs::read_to_string(&passwd_path).unwrap_or_default();
    let mut group = fs::read_to_string(&group_path).unwrap_or_default();
    let shadow = fs::read_to_string(&shadow_path)
        .unwrap_or_else(|_| "root:*:20000:0:99999:7:::\n".to_string());

    if let (Some(user), Some(_)) = (opts.user.as_deref(), user_hash.as_deref()) {
        append_line_if_missing(
            &mut passwd,
            &format!("{user}:"),
            &format!(
                "{user}:x:{FIRST_USER_UID}:{FIRST_USER_UID}:Kelp User:/home/{user}:/bin/sh"
            ),
        );
        append_line_if_missing(
            &mut group,
            &format!("{user}:"),
            &format!("{user}:x:{FIRST_USER_UID}:"),
        );

        let home_parent = root.join("home");
        fs::create_dir_all(&home_parent)
            .map_err(|e| format!("cannot create {}: {e}", home_parent.display()))?;
        fs::set_permissions(&home_parent, fs::Permissions::from_mode(0o755))
            .map_err(|e| format!("cannot chmod {}: {e}", home_parent.display()))?;
        let home = home_parent.join(user);
        fs::create_dir_all(&home)
            .map_err(|e| format!("cannot create {}: {e}", home.display()))?;
        fs::set_permissions(&home, fs::Permissions::from_mode(0o700))
            .map_err(|e| format!("cannot chmod {}: {e}", home.display()))?;
        let skel = root.join("etc/skel");
        if skel.is_dir() {
            let mut entries: Vec<_> = fs::read_dir(&skel)
                .map_err(|e| format!("cannot read {}: {e}", skel.display()))?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| format!("cannot read {}: {e}", skel.display()))?;
            entries.sort_by_key(|entry| entry.file_name());
            for entry in entries {
                let src = entry.path();
                let dest = home.join(entry.file_name());
                copy_skel_tree(&src, &dest)?;
            }
        }
        chown_tree(&home, FIRST_USER_UID, FIRST_USER_UID)?;
    }

    let shadow = update_shadow(
        &shadow,
        &root_hash,
        opts.user.as_deref().zip(user_hash.as_deref()),
    );
    write_system_file(&passwd_path, &passwd, 0o644)?;
    write_system_file(&group_path, &group, 0o644)?;
    write_system_file(&shadow_path, &shadow, 0o600)?;
    write_system_file(
        &root.join("etc/kelp/services.toml"),
        &login_services_toml(),
        0o644,
    )?;
    Ok(())
}

fn fstab(root_uuid: &str, esp_uuid: &str) -> String {
    format!(
        "# /etc/fstab - generated by kelp-install\n\
         # <file system>                              <mount point>  <type>  <options>                 <dump>  <pass>\n\
         PARTUUID={root_uuid}  /      ext2  rw,noatime               0  1\n\
         PARTUUID={esp_uuid}   /boot  vfat  rw,noatime,fmask=0022,dmask=0022  0  2\n"
    )
}

fn limine_conf(root_uuid: &str) -> String {
    format!(
        "# Kelp Linux — installed system, generated by kelp-install\n\
         timeout: 3\n\
         default_entry: 1\n\
         serial: yes\n\
         serial_baudrate: 115200\n\
         \n\
         /Kelp Linux\n\
         \x20   protocol: linux\n\
         \x20   kernel_path: boot():/vmlinuz-linux\n\
         \x20   cmdline: root=PARTUUID={root_uuid} rw rootwait init=/sbin/init console=tty0 console=ttyS0,115200 preempt=full mitigations=off nokaslr nowatchdog loglevel=4\n\
         \n\
         /Kelp Linux (verbose)\n\
         \x20   protocol: linux\n\
         \x20   kernel_path: boot():/vmlinuz-linux\n\
         \x20   cmdline: root=PARTUUID={root_uuid} rw rootwait init=/sbin/init console=tty0 console=ttyS0,115200 preempt=full mitigations=off nokaslr nowatchdog loglevel=7\n"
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
        assert!(validate_hostname("kelp").is_ok());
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
        assert!(f.contains("rw,noatime,fmask=0022"));
    }

    #[test]
    fn limine_conf_boots_installed_root_without_initramfs() {
        let c = limine_conf("11111111-2222-3333-4444-555555555555");
        assert!(c.contains("kernel_path: boot():/vmlinuz-linux"));
        assert!(c.contains("root=PARTUUID=11111111-2222-3333-4444-555555555555"));
        assert!(c.contains("init=/sbin/init"));
        // The kernel passes rootflags= as filesystem-specific mount data;
        // VFS flags like noatime are rejected by ext4 in 6.18 (Unknown
        // parameter 'noatime'), so root is mounted with plain rw and fstab
        // applies noatime after boot.
        assert!(!c.contains("rootflags="));
        assert!(!c.contains("module_path"));
        assert_eq!(c.matches("protocol: linux").count(), 2);
    }

    #[test]
    fn parses_config_file_key_values() {
        let cfg = parse_config_text(
            "# comment\n\
             disk=/dev/vda\n\
             hostname=\"kelp-test\"\n\
             efi_size=512\n\
             root_password='p#ss word'\n\
             user=tester\n\
             user_password=secret\n\
             yes=true\n",
        )
        .unwrap();
        assert_eq!(cfg.disk, Some(PathBuf::from("/dev/vda")));
        assert_eq!(cfg.hostname.as_deref(), Some("kelp-test"));
        assert_eq!(cfg.efi_mib, Some(512));
        assert_eq!(cfg.root_password.as_deref(), Some("p#ss word"));
        assert_eq!(cfg.user.as_deref(), Some("tester"));
        assert_eq!(cfg.user_password.as_deref(), Some("secret"));
        assert_eq!(cfg.yes, Some(true));

        assert!(parse_config_text("nonsense\n").is_err());
        assert!(parse_config_text("unknown=1\n").unwrap_err().contains("unknown key"));
        assert!(parse_config_text("efi_size=12\n").is_err());
        assert!(parse_config_text("yes=maybe\n").is_err());
    }

    #[test]
    fn parses_quoted_and_escaped_config_values() {
        let cfg = parse_config_text(
            "root_password=\"  lead \\\"quote\\\" and \\\\ slash  \"\n\
             user_password='keep\\this literally'\n\
             hostname=kelp\n",
        )
        .unwrap();
        assert_eq!(
            cfg.root_password.as_deref(),
            Some("  lead \"quote\" and \\ slash  ")
        );
        assert_eq!(cfg.user_password.as_deref(), Some("keep\\this literally"));
        // A quoted token with an unknown escape keeps the backslash.
        assert_eq!(parse_config_value("\"a\\nb\""), "a\\nb");
        // Unquoted values keep the original trimmed behavior.
        assert_eq!(parse_config_value("  plain value  "), "plain value");
    }

    #[test]
    fn protected_disks_are_never_install_targets() {
        assert!(is_protected_disk("sdb"));
        assert!(is_protected_disk("sdc"));
        assert!(!is_protected_disk("sda"));
        assert!(!is_protected_disk("sdd"));
        assert!(!is_protected_disk("vda"));
        assert!(!is_protected_disk("nvme0n1"));
    }

    #[test]
    fn validates_usernames() {
        assert!(validate_user("alice").is_ok());
        assert!(validate_user("_svc").is_ok());
        assert!(validate_user("user-1").is_ok());
        assert!(validate_user("").is_err());
        assert!(validate_user("root").is_err());
        assert!(validate_user("Alice").is_err());
        assert!(validate_user("1user").is_err());
        assert!(validate_user("bad name").is_err());
        assert!(validate_user(&"a".repeat(32)).is_err());
    }

    #[test]
    fn updates_shadow_without_duplicate_entries() {
        let existing = "root:*:20000:0:99999:7:::\nother:x:1:0:99999:7:::\n";
        let out = update_shadow(existing, "$6$rootsalt$hash", Some(("alice", "$6$usersalt$hash2")));
        assert_eq!(
            out,
            "root:$6$rootsalt$hash:20000:0:99999:7:::\n\
             other:x:1:0:99999:7:::\n\
             alice:$6$usersalt$hash2:20000:0:99999:7:::\n"
        );
        // Replacing an existing user entry must not duplicate it.
        let again = update_shadow(&out, "$6$new$root", Some(("alice", "$6$new$user")));
        assert_eq!(again.lines().filter(|l| l.starts_with("alice:")).count(), 1);
        assert_eq!(again.lines().filter(|l| l.starts_with("root:")).count(), 1);
        assert!(again.contains("root:$6$new$root:"));
        assert!(again.contains("alice:$6$new$user:"));
        // A missing root entry is inserted.
        let fresh = update_shadow("", "$6$root$hash", None);
        assert_eq!(fresh, "root:$6$root$hash:20000:0:99999:7:::\n");
    }

    #[test]
    fn skel_copy_preserves_hidden_directories_and_modes() {
        let unique = format!(
            "kelp-skel-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        );
        let base = std::env::temp_dir().join(unique);
        let skel = base.join("skel");
        let home = base.join("home");
        let startup = skel.join(".icewm/startup");
        let underterm = skel.join(".config/underterm/config");
        fs::create_dir_all(startup.parent().unwrap()).unwrap();
        fs::create_dir_all(underterm.parent().unwrap()).unwrap();
        fs::create_dir_all(&home).unwrap();
        fs::write(&startup, "#!/bin/sh\n").unwrap();
        fs::set_permissions(&startup, fs::Permissions::from_mode(0o755)).unwrap();
        fs::write(&underterm, "font=DejaVu\n").unwrap();
        fs::set_permissions(&underterm, fs::Permissions::from_mode(0o640)).unwrap();

        for entry in fs::read_dir(&skel).unwrap() {
            let entry = entry.unwrap();
            copy_skel_tree(&entry.path(), &home.join(entry.file_name())).unwrap();
        }

        let copied_startup = home.join(".icewm/startup");
        let copied_underterm = home.join(".config/underterm/config");
        assert_eq!(fs::read_to_string(&copied_startup).unwrap(), "#!/bin/sh\n");
        assert_eq!(
            fs::metadata(&copied_startup).unwrap().permissions().mode() & 0o777,
            0o755
        );
        assert_eq!(
            fs::read_to_string(&copied_underterm).unwrap(),
            "font=DejaVu\n"
        );
        assert_eq!(
            fs::metadata(&copied_underterm)
                .unwrap()
                .permissions()
                .mode()
                & 0o777,
            0o640
        );
        fs::remove_dir_all(&base).unwrap();
    }

    #[test]
    fn login_services_replace_passwordless_shells() {
        let cfg = login_services_toml();
        assert!(cfg.contains("exec = [\"/sbin/getty\", \"38400\", \"tty1\", \"linux\"]"));
        assert!(cfg.contains("exec /sbin/getty 115200 ttyS0 vt100"));
        assert!(cfg.contains("/usr/bin/kelp-netd"));
        assert!(cfg.contains("/etc/kelp/dev-perms.sh"));
        assert!(!cfg.contains("\"-n\"") && !cfg.contains("getty -n"));
        assert!(!cfg.contains("\"-l\"") && !cfg.contains("getty -l"));
        assert_eq!(cfg.matches("[[service]]").count(), 4);
    }
}
