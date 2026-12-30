//! kelp-genconfig — generate the tuned Kelp Linux kernel configuration.
//!
//! Usage: kelp-genconfig <kernel-source-dir> <output-config>
//!
//! Runs `make ARCH=x86_64 defconfig` in the kernel tree, applies Kelp's
//! option set directly to `.config`, resolves dependencies with
//! `make ARCH=x86_64 olddefconfig`, and copies the result to the requested
//! output path.

use std::env;
use std::ffi::OsString;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};

use kelp_genconfig::{apply_settings, SETTINGS};

const VERSION: &str = env!("CARGO_PKG_VERSION");

const USAGE: &str = "\
kelp-genconfig — generate the Kelp Linux kernel configuration

Usage: kelp-genconfig <kernel-source-dir> <output-config>

Starts from the upstream x86_64 defconfig, applies Kelp's tuning options,
resolves them with `make olddefconfig`, and writes the result to
<output-config>. Relative output paths are resolved inside the kernel tree.

Options:
  -h, --help       show this help
  -V, --version    show version
";

enum Failure {
    Usage(String),
    Runtime(String),
}

fn main() -> ExitCode {
    match run_cli() {
        Ok(()) => ExitCode::SUCCESS,
        Err(Failure::Usage(message)) => {
            eprintln!("kelp-genconfig: {message}\n\n{USAGE}");
            ExitCode::from(2)
        }
        Err(Failure::Runtime(message)) => {
            eprintln!("kelp-genconfig: error: {message}");
            ExitCode::from(1)
        }
    }
}

fn run_cli() -> Result<(), Failure> {
    let args: Vec<OsString> = env::args_os().skip(1).collect();
    if args.is_empty() {
        return Err(Failure::Usage("missing arguments".into()));
    }
    if args.len() == 1 {
        if args[0] == "-h" || args[0] == "--help" {
            print!("{USAGE}");
            return Ok(());
        }
        if args[0] == "-V" || args[0] == "--version" {
            println!("kelp-genconfig {VERSION}");
            return Ok(());
        }
    }
    if args.len() != 2 {
        return Err(Failure::Usage(format!(
            "expected 2 arguments, got {}",
            args.len()
        )));
    }

    let kernel_dir = PathBuf::from(&args[0]);
    let output_arg = PathBuf::from(&args[1]);
    generate(&kernel_dir, &output_arg).map_err(Failure::Runtime)
}

fn generate(kernel_dir: &Path, output_arg: &Path) -> Result<(), String> {
    if !kernel_dir.is_dir() {
        return Err(format!(
            "kernel source directory is not a directory: {}",
            kernel_dir.display()
        ));
    }
    if !kernel_dir.join("Makefile").is_file() {
        return Err(format!(
            "not a Linux kernel tree (missing Makefile): {}",
            kernel_dir.display()
        ));
    }

    run_make(kernel_dir, "defconfig")?;

    let config_path = kernel_dir.join(".config");
    let config = fs::read_to_string(&config_path)
        .map_err(|e| format!("failed to read {}: {e}", config_path.display()))?;
    let updated = apply_settings(&config, SETTINGS);
    write_atomic(&config_path, &updated)?;

    run_make(kernel_dir, "olddefconfig")?;

    let output_path = if output_arg.is_absolute() {
        output_arg.to_path_buf()
    } else {
        kernel_dir.join(output_arg)
    };
    copy_if_different(&config_path, &output_path)?;

    let contents = fs::read(&output_path)
        .map_err(|e| format!("failed to read {}: {e}", output_path.display()))?;
    let lines = contents.iter().filter(|&&byte| byte == b'\n').count();
    println!(
        "Kernel config generated: {} ({lines} lines)",
        output_arg.display()
    );
    Ok(())
}

fn run_make(kernel_dir: &Path, target: &str) -> Result<(), String> {
    let status = Command::new("make")
        .arg("ARCH=x86_64")
        .arg(target)
        .current_dir(kernel_dir)
        .status()
        .map_err(|e| format!("failed to run make ARCH=x86_64 {target}: {e}"))?;
    if !status.success() {
        return Err(format!("make ARCH=x86_64 {target} failed ({status})"));
    }
    Ok(())
}

fn write_atomic(path: &Path, contents: &str) -> Result<(), String> {
    let file_name = path
        .file_name()
        .ok_or_else(|| format!("invalid config path: {}", path.display()))?;
    let mut temp_name = OsString::from(".");
    temp_name.push(file_name);
    temp_name.push(format!(".kelp-tmp.{}", std::process::id()));
    let temp_path = path.with_file_name(temp_name);

    fs::write(&temp_path, contents)
        .map_err(|e| format!("failed to write {}: {e}", temp_path.display()))?;
    if let Ok(metadata) = fs::metadata(path) {
        let _ = fs::set_permissions(&temp_path, metadata.permissions());
    }
    if let Err(e) = fs::rename(&temp_path, path) {
        let _ = fs::remove_file(&temp_path);
        return Err(format!("failed to replace {}: {e}", path.display()));
    }
    Ok(())
}

fn copy_if_different(source: &Path, destination: &Path) -> Result<(), String> {
    if destination.exists() && same_file(source, destination)? {
        return Ok(());
    }
    fs::copy(source, destination)
        .map_err(|e| {
            format!(
                "failed to copy {} to {}: {e}",
                source.display(),
                destination.display()
            )
        })
        .map(|_| ())
}

fn same_file(a: &Path, b: &Path) -> Result<bool, String> {
    let meta_a = fs::metadata(a).map_err(|e| format!("failed to stat {}: {e}", a.display()))?;
    let meta_b = fs::metadata(b).map_err(|e| format!("failed to stat {}: {e}", b.display()))?;
    Ok(meta_a.dev() == meta_b.dev() && meta_a.ino() == meta_b.ino())
}
