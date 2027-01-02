//! BusyBox `ip` / `udhcpc` process helpers for DHCP lifecycle management.

use std::io;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};

pub const DEFAULT_PATH: &str = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";
pub const UDHCPC_SCRIPT: &str = "/etc/kelp/udhcpc.script";
pub const UDHCPC_BIN: &str = "udhcpc";
pub const IP_BIN: &str = "ip";

/// Resolve the udhcpc hook script; tests can point this at a harmless script.
pub fn hook_script() -> PathBuf {
    match std::env::var_os("KELP_NET_HOOK_SCRIPT") {
        Some(value) if !value.is_empty() => PathBuf::from(value),
        _ => PathBuf::from(UDHCPC_SCRIPT),
    }
}

/// PATH used to run `ip`, `udhcpc` and locate optional tools. Production uses
/// the standard BusyBox/system directories; tests can prepend fake tools.
pub fn tool_path() -> String {
    match std::env::var("KELP_NET_PATH") {
        Ok(value) if !value.is_empty() => value,
        _ => DEFAULT_PATH.to_string(),
    }
}

/// Arguments passed to BusyBox `udhcpc` for an interface.
pub fn udhcpc_args(iface: &str) -> Vec<String> {
    vec![
        "-i".to_string(),
        iface.to_string(),
        "-f".to_string(),
        "-q".to_string(),
        "-s".to_string(),
        hook_script().display().to_string(),
    ]
}

/// Spawn `udhcpc -i <iface> -f -q -s /etc/kelp/udhcpc.script` with the
/// interface's route metric exported to the hook script as `IF_METRIC`.
pub fn spawn_udhcpc(iface: &str, metric: u16) -> io::Result<Child> {
    let mut cmd = Command::new(UDHCPC_BIN);
    cmd.args(udhcpc_args(iface));
    cmd.env("PATH", tool_path());
    cmd.env("IF_METRIC", metric.to_string());
    cmd.stdin(Stdio::null());
    cmd.stdout(Stdio::null());
    cmd.stderr(Stdio::null());
    cmd.spawn()
}

/// Bring an interface administratively up: `ip link set <iface> up`.
pub fn link_up(iface: &str) -> io::Result<bool> {
    run_quiet(Command::new(IP_BIN).args(["link", "set", iface, "up"]))
}

/// Flush all addresses from an interface: `ip addr flush dev <iface>`.
pub fn flush_address(iface: &str) -> io::Result<bool> {
    run_quiet(Command::new(IP_BIN).args(["addr", "flush", "dev", iface]))
}

fn run_quiet(cmd: &mut Command) -> io::Result<bool> {
    let status = cmd
        .env("PATH", tool_path())
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()?;
    Ok(status.success())
}

/// Query the IPv4 address(es) currently assigned to an interface.
pub fn ipv4_addresses(iface: &str) -> Vec<String> {
    let output = Command::new(IP_BIN)
        .args(["-4", "addr", "show", "dev", iface])
        .env("PATH", tool_path())
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output();
    let Ok(output) = output else {
        return Vec::new();
    };
    if !output.status.success() {
        return Vec::new();
    }
    parse_ipv4_output(&String::from_utf8_lossy(&output.stdout))
}

/// Invoke the udhcpc hook script directly (for example `deconfig` when the
/// interface goes away and udhcpc could not run its own teardown). Best effort.
pub fn run_hook(iface: &str, action: &str) -> bool {
    let script = hook_script();
    if !script.is_file() {
        return false;
    }
    Command::new("/bin/sh")
        .arg(&script)
        .arg(action)
        .env("PATH", tool_path())
        .env("interface", iface)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|status| status.success())
        .unwrap_or(false)
}

/// Extract the `inet` CIDR tokens from `ip -4 addr show` output.
pub fn parse_ipv4_output(text: &str) -> Vec<String> {
    let mut addrs = Vec::new();
    for line in text.lines() {
        let mut words = line.split_whitespace();
        while let Some(word) = words.next() {
            if word == "inet" {
                if let Some(addr) = words.next() {
                    if !addrs.iter().any(|existing| existing == addr) {
                        addrs.push(addr.to_string());
                    }
                }
                break;
            }
        }
    }
    addrs
}

/// Resolve a binary path from the standard PATH directories, without relying
/// on the daemon's inherited environment.
pub fn find_in_path(program: &str) -> Option<PathBuf> {
    for dir in tool_path().split(':') {
        if dir.is_empty() {
            continue;
        }
        let candidate = Path::new(dir).join(program);
        if is_executable(&candidate) {
            return Some(candidate);
        }
    }
    None
}

pub fn is_executable(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt;
    match std::fs::metadata(path) {
        Ok(meta) => meta.is_file() && meta.permissions().mode() & 0o111 != 0,
        Err(_) => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn udhcpc_arguments_match_the_kelp_hook() {
        assert_eq!(
            udhcpc_args("eth0"),
            vec!["-i", "eth0", "-f", "-q", "-s", "/etc/kelp/udhcpc.script"]
        );
    }

    #[test]
    fn parses_ipv4_addresses_from_busybox_ip_output() {
        let text = "2: eth0: <BROADCAST,MULTICAST,UP> mtu 1500\n    inet 10.0.2.15/24 brd 10.0.2.255 scope global eth0\n    inet 10.0.2.15/24 scope global secondary eth0\n    inet 10.0.2.16/24 scope global secondary eth0\n";
        assert_eq!(
            parse_ipv4_output(text),
            vec!["10.0.2.15/24", "10.0.2.16/24"]
        );
        assert!(parse_ipv4_output("2: eth0: <UP>\n").is_empty());
    }
}
