//! End-to-end tests for `kelp-genconfig` using a fake kernel tree.
//!
//! A tiny `make` shim on PATH writes a fixture `.config` for `defconfig` and
//! appends a marker for `olddefconfig`, so the tests never need Linux sources.

use std::env;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::atomic::{AtomicU64, Ordering};

static NEXT_ID: AtomicU64 = AtomicU64::new(0);

struct TestDir {
    path: PathBuf,
}

impl TestDir {
    fn new(tag: &str) -> Self {
        let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
        let path = env::temp_dir().join(format!(
            "kelp-genconfig-{tag}-{}-{id}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).unwrap();
        Self { path }
    }
}

impl Drop for TestDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.path);
    }
}

impl std::ops::Deref for TestDir {
    type Target = Path;

    fn deref(&self) -> &Path {
        &self.path
    }
}

fn write_executable(path: &Path, contents: &str) {
    fs::write(path, contents).unwrap();
    let mut permissions = fs::metadata(path).unwrap().permissions();
    permissions.set_mode(0o755);
    fs::set_permissions(path, permissions).unwrap();
}

fn fake_kernel(root: &Path, kernel: &Path, fixture: &str, make_body: &str) {
    fs::create_dir_all(root.join("bin")).unwrap();
    fs::create_dir_all(kernel).unwrap();
    fs::write(kernel.join("Makefile"), "all:\n\t@true\n").unwrap();
    fs::write(kernel.join("defconfig.fixture"), fixture).unwrap();
    write_executable(&root.join("bin/make"), make_body);
}

fn run_genconfig(dir: &Path, args: &[&Path]) -> Output {
    let path = format!(
        "{}:{}",
        dir.join("bin").display(),
        env::var("PATH").unwrap_or_default()
    );
    let mut command = Command::new(env!("CARGO_BIN_EXE_kelp-genconfig"));
    command.env("PATH", path);
    for arg in args {
        command.arg(arg);
    }
    command.output().unwrap()
}

fn stderr(output: &Output) -> String {
    String::from_utf8_lossy(&output.stderr).into_owned()
}

fn stdout(output: &Output) -> String {
    String::from_utf8_lossy(&output.stdout).into_owned()
}

const FAKE_MAKE: &str = r#"#!/bin/sh
case " $* " in
  *" defconfig "*)
    [ "${FAKE_MAKE_FAIL:-0}" = "1" ] && exit 1
    cp defconfig.fixture .config
    ;;
  *" olddefconfig "*)
    printf '# resolved by olddefconfig\n' >> .config
    ;;
  *)
    echo "unexpected make arguments: $*" >&2
    exit 2
    ;;
esac
"#;

#[test]
fn generates_config_and_copies_to_output() {
    let dir = TestDir::new("generate");
    let kernel = dir.path.join("kernel");
    fake_kernel(
        &dir,
        &kernel,
        "CONFIG_BLK_DEV_INITRD=m\n# CONFIG_PREEMPT is not set\nCONFIG_LOCALVERSION=\"old\"\nCONFIG_DRM_AMDGPU=y\n# CONFIG_DEBUG_INFO is not set\n",
        FAKE_MAKE,
    );
    let output_path = dir.path.join("out.config");

    let output = run_genconfig(&dir, &[kernel.as_path(), output_path.as_path()]);
    assert!(output.status.success(), "stderr: {}", stderr(&output));

    let generated = fs::read_to_string(&output_path).unwrap();
    assert!(generated.starts_with("CONFIG_BLK_DEV_INITRD=y\n"));
    assert!(generated.contains("CONFIG_PREEMPT=y\n"));
    assert!(generated.contains("CONFIG_LOCALVERSION=\"-kelp\"\n"));
    assert!(generated.contains("# CONFIG_DRM_AMDGPU is not set\n"));
    assert!(generated.contains("CONFIG_DRM_BOCHS=y\n"));
    assert!(generated.contains("CONFIG_MIN_BASE_SLICE_NS=2000000\n"));
    assert!(generated.ends_with("# resolved by olddefconfig\n"));

    let kernel_config = fs::read_to_string(kernel.join(".config")).unwrap();
    assert_eq!(kernel_config, generated);

    let expected_lines = generated.bytes().filter(|&b| b == b'\n').count();
    assert!(
        stdout(&output).contains(&format!(
            "Kernel config generated: {} ({expected_lines} lines)",
            output_path.display()
        )),
        "stdout: {}",
        stdout(&output)
    );
}

#[test]
fn in_place_output_is_left_intact() {
    let dir = TestDir::new("in-place");
    let kernel = dir.path.join("kernel");
    fake_kernel(
        &dir,
        &kernel,
        "# CONFIG_LOCALVERSION is not set\nCONFIG_SCHED_BORE=m\n",
        FAKE_MAKE,
    );
    let output = run_genconfig(&dir, &[kernel.as_path(), kernel.join(".config").as_path()]);
    assert!(output.status.success(), "stderr: {}", stderr(&output));

    let generated = fs::read_to_string(kernel.join(".config")).unwrap();
    assert!(generated.contains("CONFIG_LOCALVERSION=\"-kelp\"\n"));
    assert!(generated.contains("CONFIG_SCHED_BORE=y\n"));
    assert!(generated.ends_with("# resolved by olddefconfig\n"));
}

#[test]
fn failed_defconfig_is_reported() {
    let dir = TestDir::new("make-fail");
    let kernel = dir.path.join("kernel");
    fake_kernel(&dir, &kernel, "CONFIG_A=y\n", FAKE_MAKE);
    let output_path = dir.path.join("out.config");

    let path = format!(
        "{}:{}",
        dir.path.join("bin").display(),
        env::var("PATH").unwrap_or_default()
    );
    let output = Command::new(env!("CARGO_BIN_EXE_kelp-genconfig"))
        .arg(&kernel)
        .arg(&output_path)
        .env("PATH", path)
        .env("FAKE_MAKE_FAIL", "1")
        .output()
        .unwrap();

    assert!(!output.status.success());
    assert!(stderr(&output).contains("make ARCH=x86_64 defconfig failed"));
    assert!(!output_path.exists());
}

#[test]
fn rejects_missing_kernel_tree() {
    let dir = TestDir::new("bad-tree");
    let kernel = dir.path.join("not-a-kernel");
    fs::create_dir_all(&kernel).unwrap();
    let output = run_genconfig(&dir, &[kernel.as_path(), dir.path.join("out.config").as_path()]);
    assert!(!output.status.success());
    assert!(stderr(&output).contains("not a Linux kernel tree"));
}

#[test]
fn help_version_and_usage_exit_codes() {
    let dir = TestDir::new("cli");

    let help = run_genconfig(&dir, &[Path::new("--help")]);
    assert!(help.status.success());
    assert!(stdout(&help).contains("Usage: kelp-genconfig"));

    let version = run_genconfig(&dir, &[Path::new("--version")]);
    assert!(version.status.success());
    assert!(stdout(&version).contains(env!("CARGO_PKG_VERSION")));

    let usage = run_genconfig(&dir, &[]);
    assert_eq!(usage.status.code(), Some(2));
    assert!(stderr(&usage).contains("Usage: kelp-genconfig"));
}
