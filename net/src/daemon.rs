//! `kelp-netd`: netlink/sysfs hotplug daemon, DHCP supervisor and optional
//! `wpa_supplicant` supervisor.
//!
//! The daemon keeps no configuration files of its own: interfaces are
//! discovered from `/sys/class/net`, link changes arrive on an `RTMGRP_LINK`
//! netlink socket (with a 3 s fallback reconciliation tick), and leases are
//! installed by BusyBox `udhcpc` through `/etc/kelp/udhcpc.script`.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::{self, Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::process::Child;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use crate::dhcp;
use crate::iface::{self, NicKind};
use crate::netlink::{self, LinkEventKind, NetlinkSocket, PollFd};
use crate::protocol::{self, Request, StatusRow};
use crate::wpa::{self, WpaCtrl};
use crate::{CONTROL_SOCKET, SYS_CLASS_NET, WPA_CONF, WPA_RUN_DIR};

/// Periodic reconciliation interval for carrier changes and missed events.
const FALLBACK_TICK: Duration = Duration::from_secs(3);
/// Upper bound on one poll iteration so DHCP/WPA children are reaped quickly.
const POLL_SLICE: Duration = Duration::from_millis(200);
/// Retry delay after a `udhcpc -q` run exits without a lease.
const DHCP_RETRY: Duration = Duration::from_secs(5);
/// Maximum delay between wpa_supplicant respawns.
const WPA_MAX_BACKOFF: Duration = Duration::from_secs(30);

const SIGINT: i32 = 2;
const SIGTERM: i32 = 15;

static STOP: AtomicBool = AtomicBool::new(false);

extern "C" {
    fn signal(sig: i32, handler: usize) -> usize;
}

extern "C" fn handle_signal(_sig: i32) {
    STOP.store(true, Ordering::SeqCst);
}

fn install_signal_handlers() {
    unsafe {
        signal(SIGINT, handle_signal as *const () as usize);
        signal(SIGTERM, handle_signal as *const () as usize);
    }
}

/// Runtime paths; production uses the crate constants, tests can override.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DaemonPaths {
    pub sys_net: PathBuf,
    pub control_socket: PathBuf,
    pub wpa_run_dir: PathBuf,
    pub wpa_conf: PathBuf,
}

impl Default for DaemonPaths {
    fn default() -> Self {
        Self {
            sys_net: PathBuf::from(SYS_CLASS_NET),
            control_socket: PathBuf::from(CONTROL_SOCKET),
            wpa_run_dir: PathBuf::from(WPA_RUN_DIR),
            wpa_conf: PathBuf::from(WPA_CONF),
        }
    }
}

type SharedDhcp = Arc<Mutex<BTreeMap<String, String>>>;

/// Entry point for the `kelp-netd` binary (without argument handling).
pub fn run() -> i32 {
    install_signal_handlers();
    run_with_paths(DaemonPaths::default())
}

/// Run the daemon loop with explicit paths (used by tests).
pub fn run_with_paths(paths: DaemonPaths) -> i32 {
    let shared: SharedDhcp = Arc::new(Mutex::new(BTreeMap::new()));
    let listener = match bind_control_socket(&paths.control_socket) {
        Ok(listener) => listener,
        Err(err) => {
            eprintln!(
                "kelp-netd: cannot listen on {}: {err}",
                paths.control_socket.display()
            );
            return 1;
        }
    };

    let ctrl_shared = shared.clone();
    let ctrl_paths = paths.clone();
    let _ = thread::Builder::new()
        .name("kelp-net-control".into())
        .spawn(move || control_loop(listener, ctrl_shared, ctrl_paths));
    // The listener is also owned by the thread after spawn; the original was
    // moved, so nothing to close here.

    let netlink = match NetlinkSocket::open() {
        Ok(sock) => Some(sock),
        Err(err) => {
            eprintln!("kelp-netd: netlink unavailable ({err}); falling back to polling");
            None
        }
    };

    let mut worker = Worker::new(paths.clone(), shared);
    worker.reconcile();

    let mut next_tick = Instant::now() + FALLBACK_TICK;
    while !STOP.load(Ordering::SeqCst) {
        let now = Instant::now();
        let timeout = next_tick.saturating_duration_since(now).min(POLL_SLICE);

        if let Some(sock) = &netlink {
            let mut fds = [PollFd {
                fd: sock.raw_fd(),
                events: netlink::POLLIN,
                revents: 0,
            }];
            match netlink::poll_fds(&mut fds, Some(timeout)) {
                Ok(0) => {}
                Ok(_) => {
                    if fds[0].revents & netlink::POLLIN != 0 {
                        match sock.drain_events() {
                            Ok(events) => {
                                if events.iter().any(|event| {
                                    matches!(event.kind, LinkEventKind::New | LinkEventKind::Del)
                                }) {
                                    worker.reconcile();
                                    next_tick = Instant::now() + FALLBACK_TICK;
                                }
                            }
                            Err(err) => {
                                eprintln!("kelp-netd: netlink read: {err}");
                                thread::sleep(timeout);
                            }
                        }
                    } else if fds[0].revents
                        & (netlink::POLLERR | netlink::POLLHUP | netlink::POLLNVAL)
                        != 0
                    {
                        // Recreate nothing automatically; let the fallback
                        // tick keep the network alive. Avoid a busy loop.
                        thread::sleep(timeout);
                    }
                }
                Err(err) if err.kind() == io::ErrorKind::Interrupted => {}
                Err(err) => {
                    eprintln!("kelp-netd: poll: {err}");
                    thread::sleep(timeout);
                }
            }
        } else {
            thread::sleep(timeout);
        }

        worker.poll_children();
        if Instant::now() >= next_tick {
            worker.reconcile();
            next_tick = Instant::now() + FALLBACK_TICK;
        }
    }

    worker.shutdown();
    let _ = fs::remove_file(&paths.control_socket);
    0
}

fn bind_control_socket(path: &Path) -> io::Result<UnixListener> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }
    match fs::symlink_metadata(path) {
        Ok(meta) => {
            use std::os::unix::fs::FileTypeExt;
            if meta.file_type().is_socket() || meta.file_type().is_file() {
                fs::remove_file(path)?;
            }
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => {}
        Err(err) => return Err(err),
    }
    let listener = UnixListener::bind(path)?;
    let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o600));
    Ok(listener)
}

// ------------------------------------------------------------- control server

fn control_loop(listener: UnixListener, shared: SharedDhcp, paths: DaemonPaths) {
    for stream in listener.incoming() {
        if STOP.load(Ordering::SeqCst) {
            break;
        }
        match stream {
            Ok(stream) => handle_client(stream, &shared, &paths),
            Err(err) if err.kind() == io::ErrorKind::Interrupted => continue,
            Err(_) => thread::sleep(Duration::from_millis(50)),
        }
    }
}

fn handle_client(mut stream: UnixStream, shared: &SharedDhcp, paths: &DaemonPaths) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));
    let mut data = Vec::new();
    let mut chunk = [0u8; 1024];
    loop {
        match stream.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => {
                data.extend_from_slice(&chunk[..n]);
                if data.contains(&b'\n') || data.len() > 4096 {
                    break;
                }
            }
            Err(err) if err.kind() == io::ErrorKind::Interrupted => continue,
            Err(_) => break,
        }
    }
    let response = if data.len() > 4096 {
        protocol::format_error("request too large")
    } else {
        match String::from_utf8(data) {
            Ok(text) => match protocol::parse_request(&text) {
                Ok(request) => execute_request(request, shared, paths),
                Err(err) => protocol::format_error(&err),
            },
            Err(_) => protocol::format_error("request is not valid UTF-8"),
        }
    };
    let _ = stream.write_all(response.as_bytes());
    let _ = stream.flush();
}

fn open_ctrl(paths: &DaemonPaths, name: &str, timeout: Duration) -> Result<WpaCtrl, String> {
    if !wpa::ctrl_path(&paths.wpa_run_dir, name).exists() {
        return Err("wpa_supplicant control socket not available".into());
    }
    WpaCtrl::open(&paths.wpa_run_dir, name, timeout).map_err(|err| err.to_string())
}

fn wireless_ifaces(paths: &DaemonPaths) -> Vec<String> {
    iface::list_interfaces(&paths.sys_net)
        .unwrap_or_default()
        .into_iter()
        .filter(|name| iface::classify_interface(&paths.sys_net, name) == NicKind::Wireless)
        .collect()
}

fn execute_request(request: Request, shared: &SharedDhcp, paths: &DaemonPaths) -> String {
    match request {
        Request::Status => protocol::format_status(&collect_status(paths, shared)),
        Request::Scan => {
            let ifaces = wireless_ifaces(paths);
            if ifaces.is_empty() {
                return protocol::format_error("no wireless interface found");
            }
            let mut last_err = String::from("no ready wpa_supplicant control socket");
            for name in ifaces {
                let ctrl = match open_ctrl(paths, &name, Duration::from_secs(1)) {
                    Ok(ctrl) => ctrl,
                    Err(err) => {
                        last_err = format!("{name}: {err}");
                        continue;
                    }
                };
                match wpa::scan_wifi(&ctrl) {
                    Ok(entries) => return protocol::format_scan(&entries),
                    Err(err) => last_err = format!("{name}: {err}"),
                }
            }
            protocol::format_error(&format!("scan failed: {last_err}"))
        }
        Request::Connect { ssid, psk } => {
            let ifaces = wireless_ifaces(paths);
            if ifaces.is_empty() {
                return protocol::format_error("no wireless interface found");
            }
            let mut last_err = String::from("no ready wpa_supplicant control socket");
            for name in ifaces {
                let ctrl = match open_ctrl(paths, &name, Duration::from_secs(1)) {
                    Ok(ctrl) => ctrl,
                    Err(err) => {
                        last_err = format!("{name}: {err}");
                        continue;
                    }
                };
                return match wpa::connect_wifi(&ctrl, &ssid, &psk) {
                    Ok(_) => "OK\n".to_string(),
                    Err(err) => protocol::format_error(&format!("connect failed: {err}")),
                };
            }
            protocol::format_error(&format!("connect failed: {last_err}"))
        }
        Request::Disconnect => {
            let ifaces = wireless_ifaces(paths);
            if ifaces.is_empty() {
                return protocol::format_error("no wireless interface found");
            }
            let mut any_ok = false;
            let mut errors = Vec::new();
            for name in ifaces {
                match open_ctrl(paths, &name, Duration::from_secs(1)) {
                    Ok(ctrl) => match wpa::disconnect_wifi(&ctrl) {
                        Ok(()) => any_ok = true,
                        Err(err) => errors.push(format!("{name}: {err}")),
                    },
                    Err(err) => errors.push(format!("{name}: {err}")),
                }
            }
            if any_ok {
                "OK\n".to_string()
            } else {
                protocol::format_error(&format!("disconnect failed: {}", errors.join("; ")))
            }
        }
        Request::Forget { id } => {
            let ifaces = wireless_ifaces(paths);
            if ifaces.is_empty() {
                return protocol::format_error("no wireless interface found");
            }
            let mut any_ok = false;
            let mut errors = Vec::new();
            for name in ifaces {
                match open_ctrl(paths, &name, Duration::from_secs(1)) {
                    Ok(ctrl) => match wpa::forget_network(&ctrl, id) {
                        Ok(()) => any_ok = true,
                        Err(err) => errors.push(format!("{name}: {err}")),
                    },
                    Err(err) => errors.push(format!("{name}: {err}")),
                }
            }
            if any_ok {
                "OK\n".to_string()
            } else {
                protocol::format_error(&format!("forget failed: {}", errors.join("; ")))
            }
        }
    }
}

fn collect_status(paths: &DaemonPaths, shared: &SharedDhcp) -> Vec<StatusRow> {
    let dhcp_map = shared.lock().map(|guard| guard.clone()).unwrap_or_default();
    let mut rows = Vec::new();
    let ifaces = iface::list_interfaces(&paths.sys_net).unwrap_or_default();
    for name in ifaces {
        let kind = iface::classify_interface(&paths.sys_net, &name);
        let carrier_opt = iface::read_carrier(&paths.sys_net, &name);
        let carrier = match carrier_opt {
            Some(true) => "1".to_string(),
            Some(false) => "0".to_string(),
            None => {
                iface::read_operstate(&paths.sys_net, &name).unwrap_or_else(|| "unknown".into())
            }
        };
        let dhcp_state = dhcp_map.get(&name).cloned().unwrap_or_else(|| "off".into());
        let (wpa_state, ssid) = if kind == NicKind::Wireless {
            match open_ctrl(paths, &name, Duration::from_millis(500)) {
                Ok(ctrl) => match wpa::query_status(&ctrl) {
                    Ok(status) => (
                        status.wpa_state.unwrap_or_else(|| "unknown".into()),
                        status.ssid.unwrap_or_else(|| "-".into()),
                    ),
                    Err(_) => ("error".into(), "-".into()),
                },
                Err(_) => ("down".into(), "-".into()),
            }
        } else {
            ("-".into(), "-".into())
        };
        rows.push(StatusRow {
            interface: name,
            kind: kind.name().to_string(),
            carrier,
            metric: kind.metric(),
            dhcp: dhcp_state,
            wpa: wpa_state,
            ssid,
        });
    }
    rows
}

// -------------------------------------------------------------- main worker

struct DhcpEntry {
    child: Option<Child>,
    status: &'static str,
    next_attempt: Instant,
}

struct WpaEntry {
    child: Option<Child>,
    failures: u32,
    next_attempt: Instant,
    started_at: Option<Instant>,
}

fn wpa_backoff(failures: u32) -> Duration {
    let shift = failures.saturating_sub(1).min(4);
    Duration::from_secs((2u64 << shift).min(WPA_MAX_BACKOFF.as_secs()))
}

struct Worker {
    paths: DaemonPaths,
    shared: SharedDhcp,
    dhcp: BTreeMap<String, DhcpEntry>,
    wpa: BTreeMap<String, WpaEntry>,
    /// Interfaces already flushed while their carrier is down.
    down_marked: BTreeSet<String>,
    wpa_setup_done: bool,
}

impl Worker {
    fn new(paths: DaemonPaths, shared: SharedDhcp) -> Self {
        Self {
            paths,
            shared,
            dhcp: BTreeMap::new(),
            wpa: BTreeMap::new(),
            down_marked: BTreeSet::new(),
            wpa_setup_done: false,
        }
    }

    fn publish_status(&self) {
        if let Ok(mut map) = self.shared.lock() {
            map.clear();
            for (name, entry) in &self.dhcp {
                map.insert(name.clone(), entry.status.to_string());
            }
        }
    }

    fn reconcile(&mut self) {
        let ifaces = iface::list_interfaces(&self.paths.sys_net).unwrap_or_default();
        let present: BTreeSet<String> = ifaces.iter().cloned().collect();

        // Tear down state for unplugged interfaces.
        let gone_dhcp: Vec<String> = self
            .dhcp
            .keys()
            .filter(|name| !present.contains(*name))
            .cloned()
            .collect();
        for name in gone_dhcp {
            self.stop_dhcp(&name, true);
        }
        let gone_wpa: Vec<String> = self
            .wpa
            .keys()
            .filter(|name| !present.contains(*name))
            .cloned()
            .collect();
        for name in gone_wpa {
            self.stop_wpa(&name);
        }
        self.down_marked.retain(|name| present.contains(name));

        let wpa_bin = wpa::find_wpa_supplicant();

        for name in &ifaces {
            let kind = iface::classify_interface(&self.paths.sys_net, name);

            // Bring every non-loopback NIC administratively up.
            let up = iface::read_flags(&self.paths.sys_net, name)
                .map(iface::is_link_up)
                .unwrap_or(false);
            if !up {
                let _ = dhcp::link_up(name);
            }

            if kind == NicKind::Wireless {
                if let Some(binary) = &wpa_bin {
                    self.ensure_wpa(name, binary);
                }
            }

            let carrier = iface::read_carrier(&self.paths.sys_net, name);
            if iface::wants_dhcp(kind, carrier) {
                self.down_marked.remove(name);
                self.ensure_dhcp(name, kind.metric());
            } else if self.dhcp.contains_key(name) || !self.down_marked.contains(name) {
                self.stop_dhcp(name, true);
                self.down_marked.insert(name.clone());
            }
        }

        self.publish_status();
    }

    fn ensure_dhcp(&mut self, name: &str, metric: u16) {
        let now = Instant::now();
        if !self.dhcp.contains_key(name) {
            if !dhcp::ipv4_addresses(name).is_empty() {
                self.dhcp.insert(
                    name.to_string(),
                    DhcpEntry {
                        child: None,
                        status: "bound",
                        next_attempt: now,
                    },
                );
                return;
            }
            match dhcp::spawn_udhcpc(name, metric) {
                Ok(child) => {
                    self.dhcp.insert(
                        name.to_string(),
                        DhcpEntry {
                            child: Some(child),
                            status: "discovering",
                            next_attempt: now + DHCP_RETRY,
                        },
                    );
                }
                Err(_) => {
                    self.dhcp.insert(
                        name.to_string(),
                        DhcpEntry {
                            child: None,
                            status: "error",
                            next_attempt: now + DHCP_RETRY,
                        },
                    );
                }
            }
            return;
        }

        let entry = self.dhcp.get_mut(name).expect("entry checked above");
        if let Some(child) = entry.child.as_mut() {
            match child.try_wait() {
                Ok(None) => return,
                Ok(Some(_)) => {
                    entry.child = None;
                    entry.next_attempt = now + DHCP_RETRY;
                }
                Err(_) => {
                    if let Some(mut child) = entry.child.take() {
                        let _ = child.kill();
                        let _ = child.wait();
                    }
                    entry.next_attempt = now + DHCP_RETRY;
                }
            }
        }

        if !dhcp::ipv4_addresses(name).is_empty() {
            entry.status = "bound";
            entry.next_attempt = now;
            return;
        }
        if entry.status == "bound" {
            entry.status = "discovering";
            entry.next_attempt = now;
        }
        if now < entry.next_attempt {
            return;
        }
        match dhcp::spawn_udhcpc(name, metric) {
            Ok(child) => {
                entry.child = Some(child);
                entry.status = "discovering";
                entry.next_attempt = now + DHCP_RETRY;
            }
            Err(_) => {
                entry.status = "error";
                entry.next_attempt = now + DHCP_RETRY;
            }
        }
    }

    fn stop_dhcp(&mut self, name: &str, flush: bool) {
        if let Some(mut entry) = self.dhcp.remove(name) {
            if let Some(mut child) = entry.child.take() {
                let _ = child.kill();
                let _ = child.wait();
            }
        }
        if flush {
            dhcp::run_hook(name, "deconfig");
            let _ = dhcp::flush_address(name);
        }
    }

    fn ensure_wpa(&mut self, name: &str, binary: &Path) {
        let now = Instant::now();
        if let Some(entry) = self.wpa.get_mut(name) {
            if let Some(child) = entry.child.as_mut() {
                match child.try_wait() {
                    Ok(None) => return,
                    Ok(Some(_)) => {
                        entry.child = None;
                        entry.failures = entry.failures.saturating_add(1);
                        entry.started_at = None;
                        entry.next_attempt = now + wpa_backoff(entry.failures);
                    }
                    Err(_) => {
                        if let Some(mut child) = entry.child.take() {
                            let _ = child.kill();
                            let _ = child.wait();
                        }
                        entry.failures = entry.failures.saturating_add(1);
                        entry.started_at = None;
                        entry.next_attempt = now + wpa_backoff(entry.failures);
                    }
                }
            }
            if now < entry.next_attempt {
                return;
            }
        } else {
            self.wpa.insert(
                name.to_string(),
                WpaEntry {
                    child: None,
                    failures: 0,
                    next_attempt: now,
                    started_at: None,
                },
            );
        }

        if !self.wpa_setup_done {
            if wpa::ensure_wpa_setup(&self.paths.wpa_run_dir, &self.paths.wpa_conf).is_err() {
                return;
            }
            self.wpa_setup_done = true;
        }

        let ctrl = wpa::ctrl_path(&self.paths.wpa_run_dir, name);
        let _ = fs::remove_file(&ctrl);
        let spawned =
            wpa::spawn_wpa_supplicant(binary, name, &self.paths.wpa_conf, &self.paths.wpa_run_dir);
        let entry = self.wpa.get_mut(name).expect("entry inserted above");
        match spawned {
            Ok(child) => {
                entry.child = Some(child);
                entry.started_at = Some(now);
            }
            Err(_) => {
                entry.failures = entry.failures.saturating_add(1);
                entry.next_attempt = now + wpa_backoff(entry.failures);
            }
        }
    }

    fn stop_wpa(&mut self, name: &str) {
        if let Some(mut entry) = self.wpa.remove(name) {
            if let Some(mut child) = entry.child.take() {
                let _ = child.kill();
                let _ = child.wait();
            }
        }
        let _ = fs::remove_file(wpa::ctrl_path(&self.paths.wpa_run_dir, name));
    }

    fn poll_children(&mut self) {
        let now = Instant::now();
        for (name, entry) in self.dhcp.iter_mut() {
            let mut exited = false;
            if let Some(child) = entry.child.as_mut() {
                match child.try_wait() {
                    Ok(None) => {}
                    Ok(Some(_)) => {
                        entry.child = None;
                        exited = true;
                    }
                    Err(_) => {
                        if let Some(mut child) = entry.child.take() {
                            let _ = child.kill();
                            let _ = child.wait();
                        }
                        exited = true;
                    }
                }
            }
            if exited {
                if !dhcp::ipv4_addresses(name).is_empty() {
                    entry.status = "bound";
                    entry.next_attempt = now;
                } else {
                    entry.status = "retrying";
                    if entry.next_attempt > now + DHCP_RETRY {
                        entry.next_attempt = now + DHCP_RETRY;
                    }
                }
            }
        }

        for entry in self.wpa.values_mut() {
            if let Some(child) = entry.child.as_mut() {
                match child.try_wait() {
                    Ok(None) => {
                        if entry
                            .started_at
                            .map(|started| now.duration_since(started) >= Duration::from_secs(10))
                            .unwrap_or(false)
                        {
                            entry.failures = 0;
                        }
                    }
                    Ok(Some(_)) => {
                        entry.child = None;
                        entry.started_at = None;
                        entry.failures = entry.failures.saturating_add(1);
                        entry.next_attempt = now + wpa_backoff(entry.failures);
                    }
                    Err(_) => {
                        if let Some(mut child) = entry.child.take() {
                            let _ = child.kill();
                            let _ = child.wait();
                        }
                        entry.started_at = None;
                        entry.failures = entry.failures.saturating_add(1);
                        entry.next_attempt = now + wpa_backoff(entry.failures);
                    }
                }
            }
        }
        self.publish_status();
    }

    fn shutdown(&mut self) {
        for (_, mut entry) in std::mem::take(&mut self.dhcp) {
            if let Some(mut child) = entry.child.take() {
                let _ = child.kill();
                let _ = child.wait();
            }
        }
        let names: Vec<String> = self.wpa.keys().cloned().collect();
        for name in names {
            self.stop_wpa(&name);
        }
        self.publish_status();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testutil::TempDir;

    #[test]
    fn backoff_is_capped() {
        assert_eq!(wpa_backoff(1), Duration::from_secs(2));
        assert_eq!(wpa_backoff(2), Duration::from_secs(4));
        assert_eq!(wpa_backoff(3), Duration::from_secs(8));
        assert_eq!(wpa_backoff(4), Duration::from_secs(16));
        assert_eq!(wpa_backoff(5), Duration::from_secs(30));
        assert_eq!(wpa_backoff(50), Duration::from_secs(30));
    }

    #[test]
    fn status_reports_sysfs_interfaces_without_wpa() {
        let tmp = TempDir::new("daemon-status");
        let sys_net = tmp.path().join("sys");
        fs::create_dir_all(sys_net.join("eth0")).unwrap();
        fs::write(sys_net.join("eth0/carrier"), "1\n").unwrap();
        fs::write(sys_net.join("eth0/flags"), "0x1003\n").unwrap();
        fs::create_dir_all(sys_net.join("usb0")).unwrap();
        fs::write(sys_net.join("usb0/carrier"), "0\n").unwrap();
        fs::create_dir_all(sys_net.join("wlan0/wireless")).unwrap();
        fs::write(sys_net.join("wlan0/carrier"), "0\n").unwrap();

        let paths = DaemonPaths {
            sys_net,
            control_socket: tmp.path().join("control.sock"),
            wpa_run_dir: tmp.path().join("wpa"),
            wpa_conf: tmp.path().join("wpa.conf"),
        };
        let shared: SharedDhcp = Arc::new(Mutex::new(BTreeMap::new()));
        shared.lock().unwrap().insert("eth0".into(), "bound".into());
        let rows = collect_status(&paths, &shared);
        assert_eq!(rows.len(), 3);

        let eth = rows.iter().find(|r| r.interface == "eth0").unwrap();
        assert_eq!(eth.kind, "wired");
        assert_eq!(eth.carrier, "1");
        assert_eq!(eth.metric, 100);
        assert_eq!(eth.dhcp, "bound");
        assert_eq!(eth.wpa, "-");
        assert_eq!(eth.ssid, "-");

        let usb = rows.iter().find(|r| r.interface == "usb0").unwrap();
        assert_eq!(usb.kind, "usb-tethering");
        assert_eq!(usb.metric, 200);
        assert_eq!(usb.dhcp, "off");

        let wifi = rows.iter().find(|r| r.interface == "wlan0").unwrap();
        assert_eq!(wifi.kind, "wireless");
        assert_eq!(wifi.metric, 300);
        assert_eq!(wifi.wpa, "down");
        assert_eq!(wifi.ssid, "-");

        let table = protocol::format_status(&rows);
        assert!(table.contains("eth0\twired\t1\t100\tbound\t-\t-\n"));
        assert!(table.contains("usb0\tusb-tethering\t0\t200\toff\t-\t-\n"));
        assert!(table.contains("wlan0\twireless\t0\t300\toff\tdown\t-\n"));
    }

    #[test]
    fn control_socket_handles_a_status_request() {
        let tmp = TempDir::new("daemon-control");
        let sys_net = tmp.path().join("sys");
        fs::create_dir_all(sys_net.join("eth0")).unwrap();
        fs::write(sys_net.join("eth0/carrier"), "1\n").unwrap();
        let paths = DaemonPaths {
            sys_net,
            control_socket: tmp.path().join("control.sock"),
            wpa_run_dir: tmp.path().join("wpa"),
            wpa_conf: tmp.path().join("wpa.conf"),
        };
        let shared: SharedDhcp = Arc::new(Mutex::new(BTreeMap::new()));
        let (client, server) = UnixStream::pair().unwrap();
        let server_paths = paths.clone();
        let server_shared = shared.clone();
        let handle = thread::spawn(move || handle_client(server, &server_shared, &server_paths));
        let mut client = client;
        client.write_all(b"STATUS\n").unwrap();
        client.shutdown(std::net::Shutdown::Write).unwrap();
        let mut response = String::new();
        client.read_to_string(&mut response).unwrap();
        handle.join().unwrap();
        assert!(response.starts_with(&format!("{}\n", protocol::STATUS_HEADER)));
        assert!(response.contains("eth0\twired\t1\t100\toff\t-\t-\n"));
    }

    #[test]
    fn control_socket_reports_errors_without_wireless() {
        let tmp = TempDir::new("daemon-nowifi");
        let sys_net = tmp.path().join("sys");
        fs::create_dir_all(sys_net.join("eth0")).unwrap();
        let paths = DaemonPaths {
            sys_net,
            control_socket: tmp.path().join("control.sock"),
            wpa_run_dir: tmp.path().join("wpa"),
            wpa_conf: tmp.path().join("wpa.conf"),
        };
        let shared: SharedDhcp = Arc::new(Mutex::new(BTreeMap::new()));
        let (client, server) = UnixStream::pair().unwrap();
        let server_paths = paths.clone();
        let server_shared = shared.clone();
        let handle = thread::spawn(move || handle_client(server, &server_shared, &server_paths));
        let mut client = client;
        client.write_all(b"SCAN\n").unwrap();
        client.shutdown(std::net::Shutdown::Write).unwrap();
        let mut response = String::new();
        client.read_to_string(&mut response).unwrap();
        handle.join().unwrap();
        assert_eq!(response, "ERR no wireless interface found\n");
    }

    #[test]
    fn control_socket_rejects_malformed_requests() {
        let tmp = TempDir::new("daemon-bad");
        let paths = DaemonPaths {
            sys_net: tmp.path().join("sys"),
            control_socket: tmp.path().join("control.sock"),
            wpa_run_dir: tmp.path().join("wpa"),
            wpa_conf: tmp.path().join("wpa.conf"),
        };
        let shared: SharedDhcp = Arc::new(Mutex::new(BTreeMap::new()));
        let (client, server) = UnixStream::pair().unwrap();
        let handle = thread::spawn(move || handle_client(server, &shared, &paths));
        let mut client = client;
        client.write_all(b"BOGUS\n").unwrap();
        client.shutdown(std::net::Shutdown::Write).unwrap();
        let mut response = String::new();
        client.read_to_string(&mut response).unwrap();
        handle.join().unwrap();
        assert!(response.starts_with("ERR unknown command"));
    }

    #[test]
    fn binds_and_replaces_stale_control_socket() {
        let tmp = TempDir::new("daemon-bind");
        let path = tmp.path().join("nested/control.sock");
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, b"stale").unwrap();
        let listener = bind_control_socket(&path).unwrap();
        let mode = fs::metadata(&path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);
        drop(listener);
    }
}
