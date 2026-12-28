//! peregrine-init — PID 1 and service supervisor for Peregrine Linux.
//!
//! Small on purpose: mount the pseudo filesystems, set the hostname, run the
//! one-shot `/etc/peregrine/rc`, then supervise the services declared in
//! `/etc/peregrine/services.toml`. No dbus, no shell parsing, no PID files.
//!
//! Services are respawned when they exit, with a short backoff for crash
//! loops. SIGTERM/SIGINT (including Ctrl-Alt-Del) shut everything down and
//! power the machine off.

use std::ffi::CString;
use std::fs;
use std::os::unix::process::ExitStatusExt;
use std::path::Path;
use std::process::{Child, Command, ExitStatus, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use serde::Deserialize;

const VERSION: &str = env!("CARGO_PKG_VERSION");
const SERVICES_PATH: &str = "/etc/peregrine/services.toml";
const RC_PATH: &str = "/etc/peregrine/rc";

static SHUTDOWN: AtomicBool = AtomicBool::new(false);

#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct ServiceSpec {
    pub name: String,
    pub exec: Vec<String>,
    #[serde(default = "default_true")]
    pub respawn: bool,
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Default, Deserialize)]
struct ConfigFile {
    #[serde(default)]
    service: Vec<ServiceSpec>,
}

/// Parse and validate a services.toml document.
pub fn parse_services(text: &str) -> Result<Vec<ServiceSpec>, String> {
    let cfg: ConfigFile = toml::from_str(text).map_err(|e| e.to_string())?;
    let mut seen = std::collections::BTreeSet::new();
    for svc in &cfg.service {
        if svc.name.is_empty() {
            return Err("service name must not be empty".into());
        }
        if !seen.insert(svc.name.clone()) {
            return Err(format!("duplicate service name '{}'", svc.name));
        }
        if svc.exec.is_empty() || svc.exec[0].is_empty() {
            return Err(format!("service '{}' has an empty exec", svc.name));
        }
    }
    Ok(cfg.service)
}

extern "C" fn handle_shutdown(_sig: libc::c_int) {
    SHUTDOWN.store(true, Ordering::SeqCst);
}

fn install_signal_handlers() {
    let handler = handle_shutdown as extern "C" fn(libc::c_int) as usize;
    unsafe {
        libc::signal(libc::SIGTERM, handler);
        libc::signal(libc::SIGINT, handler);
        libc::signal(libc::SIGHUP, libc::SIG_IGN);
    }
}

fn cstr(s: &str) -> CString {
    CString::new(s).unwrap_or_else(|_| CString::new("").unwrap())
}

fn mount_fs(source: &str, target: &str, fstype: &str, flags: libc::c_ulong, data: &str) -> bool {
    let _ = fs::create_dir_all(target);
    let src = cstr(source);
    let tgt = cstr(target);
    let fs_type = cstr(fstype);
    let opts = cstr(data);
    let rc = unsafe {
        libc::mount(
            src.as_ptr(),
            tgt.as_ptr(),
            fs_type.as_ptr(),
            flags,
            opts.as_ptr() as *const libc::c_void,
        )
    };
    if rc != 0 {
        let err = std::io::Error::last_os_error();
        // Running in an unprivileged test environment, mounts are expected to
        // fail; at boot they must succeed.
        eprintln!("peregrine-init: mount {fstype} on {target}: {err}");
        false
    } else {
        true
    }
}

fn mount_pseudo_filesystems() {
    let _ = fs::create_dir_all("/dev");
    mount_fs("devtmpfs", "/dev", "devtmpfs", 0, "mode=0755");
    mount_fs("devpts", "/dev/pts", "devpts", 0, "gid=5,mode=0620");
    mount_fs("proc", "/proc", "proc", 0, "");
    mount_fs("sysfs", "/sys", "sysfs", 0, "");
    mount_fs("tmpfs", "/run", "tmpfs", 0, "mode=0755");
    mount_fs("tmpfs", "/tmp", "tmpfs", 0, "mode=1777");
    mount_fs("tmpfs", "/dev/shm", "tmpfs", 0, "mode=1777");
    mount_fs("cgroup2", "/sys/fs/cgroup", "cgroup2", 0, "");
}

fn set_hostname() {
    if let Ok(raw) = fs::read_to_string("/etc/hostname") {
        let name = raw.trim();
        if !name.is_empty() {
            let c = cstr(name);
            unsafe {
                libc::sethostname(c.as_ptr(), name.len());
            }
        }
    }
}

/// Run the one-shot boot script, if present.
fn run_rc() {
    if !Path::new(RC_PATH).exists() {
        return;
    }
    match Command::new("/bin/sh").arg(RC_PATH).status() {
        Ok(status) if status.success() => {}
        Ok(status) => eprintln!("peregrine-init: {RC_PATH} exited with {status}"),
        Err(e) => eprintln!("peregrine-init: cannot run {RC_PATH}: {e}"),
    }
}

fn open_console() -> Option<fs::File> {
    fs::OpenOptions::new()
        .read(true)
        .write(true)
        .open("/dev/console")
        .ok()
}

struct Service {
    spec: ServiceSpec,
    child: Option<Child>,
    /// Exit status collected by the orphan reaper (waitpid(-1)), which can
    /// observe a service child before `Child::try_wait` does.
    reaped: Option<ExitStatus>,
    started_at: Option<Instant>,
    next_spawn: Instant,
    quick_failures: u32,
    logged_starts: u32,
    /// Whether this service has ever been spawned. `respawn = false` means
    /// "start once and do not restart", not "never start".
    started_once: bool,
}

impl Service {
    fn new(spec: ServiceSpec) -> Self {
        Service {
            spec,
            child: None,
            reaped: None,
            started_at: None,
            next_spawn: Instant::now(),
            quick_failures: 0,
            logged_starts: 0,
            started_once: false,
        }
    }

    fn wants_spawn(&self) -> bool {
        self.child.is_none()
            && !SHUTDOWN.load(Ordering::SeqCst)
            && (self.spec.respawn || !self.started_once)
            && Instant::now() >= self.next_spawn
    }

    fn spawn(&mut self, console: &Option<fs::File>) {
        let mut cmd = Command::new(&self.spec.exec[0]);
        cmd.args(&self.spec.exec[1..]);
        cmd.stdin(Stdio::null());
        cmd.env("PATH", "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin");
        cmd.env("HOME", "/root");
        cmd.env("SHELL", "/bin/sh");
        cmd.env("ENV", "/etc/profile");
        // getty and friends open their own terminal; everything else logs to
        // the console so boot problems are visible on serial.
        if let Some(file) = console {
            if let Ok(out) = file.try_clone() {
                cmd.stdout(Stdio::from(out));
            }
            if let Ok(err) = file.try_clone() {
                cmd.stderr(Stdio::from(err));
            }
        }
        match cmd.spawn() {
            Ok(child) => {
                if self.logged_starts < 3 {
                    eprintln!(
                        "peregrine-init: started service '{}' (pid {})",
                        self.spec.name,
                        child.id()
                    );
                    self.logged_starts += 1;
                }
                self.child = Some(child);
                self.started_at = Some(Instant::now());
            }
            Err(e) => {
                eprintln!(
                    "peregrine-init: failed to start service '{}': {e}",
                    self.spec.name
                );
                self.next_spawn = Instant::now() + Duration::from_secs(2);
            }
        }
    }

    fn poll(&mut self, console: &Option<fs::File>) {
        if self.child.is_some() {
            let status = if let Some(status) = self.reaped.take() {
                // Already collected by reap_orphans(); the Child handle is
                // stale now and must not be waited on again.
                self.child = None;
                Some(status)
            } else {
                match self.child.as_mut().unwrap().try_wait() {
                    Ok(Some(status)) => {
                        self.child = None;
                        Some(status)
                    }
                    Ok(None) => None,
                    Err(e) => {
                        eprintln!(
                            "peregrine-init: error waiting on service '{}': {e}",
                            self.spec.name
                        );
                        self.child = None;
                        None
                    }
                }
            };
            if let Some(status) = status {
                let ran = self.started_at.take().map(|t| t.elapsed()).unwrap_or_default();
                eprintln!(
                    "peregrine-init: service '{}' exited ({status}) after {:.1}s",
                    self.spec.name,
                    ran.as_secs_f64()
                );
                if ran < Duration::from_secs(2) {
                    self.quick_failures = self.quick_failures.saturating_add(1);
                } else {
                    self.quick_failures = 0;
                }
                if self.spec.respawn && !SHUTDOWN.load(Ordering::SeqCst) {
                    let backoff_ms = (500u64 << self.quick_failures.min(4)).min(5000);
                    self.next_spawn = Instant::now() + Duration::from_millis(backoff_ms);
                }
            }
        }
        if self.wants_spawn() {
            self.started_once = true;
            self.spawn(console);
        }
    }
}

/// Reap zombies that are not direct service children (orphans reparented to
/// PID 1). Service children seen here have their status handed to the
/// service so it can respawn with the usual backoff.
fn reap_orphans(services: &mut [Service]) {
    loop {
        let mut status: libc::c_int = 0;
        let pid = unsafe { libc::waitpid(-1, &mut status, libc::WNOHANG) };
        if pid <= 0 {
            break;
        }
        if let Some(svc) = services
            .iter_mut()
            .find(|s| s.child.as_ref().map(|c| c.id() as libc::pid_t) == Some(pid))
        {
            svc.reaped = Some(ExitStatus::from_raw(status));
        }
    }
}

fn emergency_spec() -> ServiceSpec {
    ServiceSpec {
        name: "emergency".into(),
        exec: vec![
            "/sbin/getty".into(),
            "-n".into(),
            "-l".into(),
            "/bin/sh".into(),
            "38400".into(),
            "tty1".into(),
            "linux".into(),
        ],
        respawn: true,
    }
}

fn shutdown(services: &mut [Service]) -> ! {
    eprintln!("peregrine-init: shutting down");
    for svc in services.iter() {
        if let Some(child) = &svc.child {
            unsafe {
                libc::kill(child.id() as libc::pid_t, libc::SIGTERM);
            }
        }
    }
    let deadline = Instant::now() + Duration::from_millis(800);
    while Instant::now() < deadline {
        let mut any_alive = false;
        for svc in services.iter_mut() {
            if let Some(child) = svc.child.as_mut() {
                match child.try_wait() {
                    Ok(Some(_)) => svc.child = None,
                    Ok(None) => any_alive = true,
                    Err(_) => svc.child = None,
                }
            }
        }
        if !any_alive {
            break;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    for svc in services.iter_mut() {
        if let Some(child) = svc.child.as_mut() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
    unsafe {
        libc::sync();
        libc::reboot(libc::LINUX_REBOOT_CMD_POWER_OFF);
    }
    // reboot(2) only returns if we are not really PID 1 (e.g. a test).
    loop {
        std::thread::sleep(Duration::from_secs(3600));
    }
}

fn check_config(path: &str) -> i32 {
    let text = match fs::read_to_string(path) {
        Ok(t) => t,
        Err(e) => {
            eprintln!("peregrine-init: cannot read {path}: {e}");
            return 1;
        }
    };
    match parse_services(&text) {
        Ok(services) => {
            let mut bad = false;
            for svc in &services {
                let exists = Path::new(&svc.exec[0]).exists();
                println!(
                    "{}: {} ({})",
                    svc.name,
                    svc.exec.join(" "),
                    if exists { "ok" } else {
                        bad = true;
                        "missing binary"
                    }
                );
            }
            println!("{} service(s), config valid", services.len());
            if bad {
                1
            } else {
                0
            }
        }
        Err(e) => {
            eprintln!("peregrine-init: invalid config: {e}");
            1
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("--version") | Some("-V") => {
            println!("peregrine-init {VERSION}");
            return;
        }
        Some("--help") | Some("-h") => {
            println!("peregrine-init {VERSION}\n\nPID 1 for Peregrine Linux.\n\n  --version             print version\n  --check-config [PATH] validate a services.toml and exit");
            return;
        }
        Some("--check-config") => {
            let path = args.get(1).map(String::as_str).unwrap_or(SERVICES_PATH);
            std::process::exit(check_config(path));
        }
        _ => {}
    }

    if unsafe { libc::getpid() } != 1 {
        eprintln!("peregrine-init: must be run as PID 1");
        std::process::exit(2);
    }
    install_signal_handlers();

    mount_pseudo_filesystems();
    let console = open_console();
    set_hostname();
    run_rc();

    let services = match fs::read_to_string(SERVICES_PATH) {
        Ok(text) => match parse_services(&text) {
            Ok(list) if !list.is_empty() => list,
            Ok(_) => {
                eprintln!("peregrine-init: {SERVICES_PATH} has no services; starting emergency shell");
                vec![emergency_spec()]
            }
            Err(e) => {
                eprintln!("peregrine-init: {SERVICES_PATH} is invalid ({e}); starting emergency shell");
                vec![emergency_spec()]
            }
        },
        Err(e) => {
            eprintln!("peregrine-init: cannot read {SERVICES_PATH} ({e}); starting emergency shell");
            vec![emergency_spec()]
        }
    };

    let mut services: Vec<Service> = services.into_iter().map(Service::new).collect();
    let mut announced_boot = false;
    loop {
        if SHUTDOWN.load(Ordering::SeqCst) {
            shutdown(&mut services);
        }
        for svc in services.iter_mut() {
            svc.poll(&console);
        }
        reap_orphans(&mut services);
        if !announced_boot {
            eprintln!("peregrine-init: boot complete");
            announced_boot = true;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_valid_services() {
        let text = r#"
[[service]]
name = "tty1"
exec = ["/sbin/getty", "-n", "-l", "/bin/sh", "38400", "tty1", "linux"]

[[service]]
name = "oneshot"
exec = ["/usr/bin/true"]
respawn = false
"#;
        let services = parse_services(text).unwrap();
        assert_eq!(services.len(), 2);
        assert_eq!(services[0].name, "tty1");
        assert!(services[0].respawn);
        assert_eq!(services[1].exec, vec!["/usr/bin/true"]);
        assert!(!services[1].respawn);
    }

    #[test]
    fn rejects_duplicates_and_empty_execs() {
        let dup = r#"
[[service]]
name = "a"
exec = ["/bin/sh"]

[[service]]
name = "a"
exec = ["/bin/sh"]
"#;
        assert!(parse_services(dup).unwrap_err().contains("duplicate"));

        let empty = r#"
[[service]]
name = "a"
exec = []
"#;
        assert!(parse_services(empty).unwrap_err().contains("empty exec"));

        let noname = r#"
[[service]]
name = ""
exec = ["/bin/sh"]
"#;
        assert!(parse_services(noname).unwrap_err().contains("must not be empty"));
    }

    #[test]
    fn rejects_malformed_toml() {
        assert!(parse_services("[[service]\nname = ").is_err());
    }

    #[test]
    fn empty_document_is_valid_and_empty() {
        assert!(parse_services("").unwrap().is_empty());
    }

    #[test]
    fn one_shot_service_spawns_once_but_respawning_spawns_again() {
        let one_shot = ServiceSpec {
            name: "oneshot".into(),
            exec: vec!["/bin/true".into()],
            respawn: false,
        };
        let mut svc = Service::new(one_shot);
        assert!(svc.wants_spawn(), "respawn = false must still start once");
        svc.started_once = true;
        assert!(!svc.wants_spawn(), "one-shot service must not restart");

        let respawn = ServiceSpec {
            name: "respawn".into(),
            exec: vec!["/bin/true".into()],
            respawn: true,
        };
        let mut svc = Service::new(respawn);
        assert!(svc.wants_spawn());
        svc.started_once = true;
        assert!(svc.wants_spawn(), "respawn = true may start again");
    }
}
