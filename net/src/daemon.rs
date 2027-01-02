//! `kelp-netd`: hotplug network manager daemon.
//!
//! Single-threaded event loop: a raw `NETLINK_ROUTE`/`RTMGRP_LINK` socket
//! wakes it for link changes, a 3-second fallback tick covers drivers that do
//! not emit link events, and a 200 ms poll slice reaps children with
//! `try_wait`. The control socket is polled in the same loop, so there is no
//! control thread, mutex or shared state to keep resident.
//!
//! The daemon keeps no configuration files of its own: interfaces are
//! discovered from `/sys/class/net`, leases are installed by BusyBox
//! `udhcpc` through `/etc/kelp/udhcpc.script`, and the optional
//! `wpa_supplicant` is supervised when installed.

use std::collections::BTreeMap;
use std::env;
use std::fs;
use std::io::{self, Read, Write};
use std::os::fd::AsRawFd;
use std::os::raw::c_int;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::process::Child;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::{Duration, Instant};

use crate::dhcp::{self, flush_address, link_up, spawn_udhcpc};
use crate::iface::{self, NicKind};
use crate::netlink::{self, LinkEventKind, NetlinkSocket, PollFd};
use crate::protocol::{self, Request, StatusRow};
use crate::wpa::{self, WpaCtrl};
use crate::{CONTROL_SOCKET, SYS_CLASS_NET, WPA_CONF, WPA_RUN_DIR};

/// Periodic reconciliation interval for carrier changes and missed events.
const FALLBACK_TICK: Duration = Duration::from_secs(3);
/// Upper bound on one poll iteration so DHCP/WPA children are reaped quickly.
const POLL_SLICE: Duration = Duration::from_millis(200);
/// Initial retry delay after a DHCP/WPA failure.
const INITIAL_RETRY: Duration = Duration::from_secs(1);
/// Maximum delay between retries.
const MAX_RETRY: Duration = Duration::from_secs(15);
/// `udhcpc -q` exits after obtaining a lease. Keep the address and re-run
/// DHCP after half of a typical 24-hour lease (T1) to renew it.
const LEASE_RENEW_AFTER: Duration = Duration::from_secs(12 * 60 * 60);
/// How long `CONNECT` waits for the wpa_supplicant control socket.
const CONNECT_CTRL_WAIT: Duration = Duration::from_secs(2);
/// How long `CONNECT` waits for WPA association (must fit the CLI read timeout
/// together with the DHCP wait below).
const CONNECT_ASSOC_TIMEOUT: Duration = Duration::from_secs(10);
/// How long `CONNECT` waits for a DHCP lease after association.
const CONNECT_DHCP_TIMEOUT: Duration = Duration::from_secs(6);
/// Poll interval while `CONNECT` waits for association or DHCP.
const CONNECT_POLL: Duration = Duration::from_millis(100);

const SIGINT: c_int = 2;
const SIGPIPE: c_int = 13;
const SIGTERM: c_int = 15;
const SIG_IGN: usize = 1;

static SHUTDOWN: AtomicBool = AtomicBool::new(false);

extern "C" {
    fn signal(sig: c_int, handler: usize) -> usize;
}

extern "C" fn handle_shutdown(_sig: c_int) {
    SHUTDOWN.store(true, Ordering::SeqCst);
}

fn install_signal_handlers() {
    let handler = handle_shutdown as extern "C" fn(c_int) as usize;
    unsafe {
        signal(SIGTERM, handler);
        signal(SIGINT, handler);
        signal(SIGPIPE, SIG_IGN);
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum DhcpPhase {
    Inactive,
    Running,
    Bound,
    Retry,
}

struct IfaceState {
    kind: NicKind,
    carrier_ever_up: bool,
    dhcp_child: Option<Child>,
    dhcp: DhcpPhase,
    dhcp_started: bool,
    next_dhcp: Instant,
    dhcp_backoff: Duration,
    last_dhcp_error: Option<String>,
    wpa_child: Option<Child>,
    wpa_started: bool,
    next_wpa: Instant,
    wpa_backoff: Duration,
}

impl IfaceState {
    fn new(kind: NicKind, now: Instant) -> Self {
        Self {
            kind,
            carrier_ever_up: false,
            dhcp_child: None,
            dhcp: DhcpPhase::Inactive,
            dhcp_started: false,
            next_dhcp: now,
            dhcp_backoff: INITIAL_RETRY,
            last_dhcp_error: None,
            wpa_child: None,
            wpa_started: false,
            next_wpa: now,
            wpa_backoff: INITIAL_RETRY,
        }
    }
}

/// USB tethering starts as soon as its interface is up (its carrier can be
/// missing or still 0 at that point), but a carrier drop after it has been up
/// means the tether disconnected and releases the lease.
fn dhcp_should_run(state: &IfaceState, carrier: Option<bool>) -> bool {
    match state.kind {
        NicKind::UsbTethering => !(carrier == Some(false) && state.carrier_ever_up),
        kind => iface::wants_dhcp(kind, carrier),
    }
}

fn next_backoff(current: Duration) -> Duration {
    (current * 2).min(MAX_RETRY)
}

fn stop_dhcp(iface: &str, state: &mut IfaceState, flush: bool, now: Instant) {
    if let Some(mut child) = state.dhcp_child.take() {
        let _ = child.kill();
        let _ = child.wait();
    }
    if flush {
        // Best effort: the interface may already be gone on unplug.
        let _ = dhcp::run_hook(iface, "deconfig");
        let _ = flush_address(iface);
    }
    state.dhcp = DhcpPhase::Inactive;
    state.dhcp_started = false;
    state.dhcp_backoff = INITIAL_RETRY;
    state.last_dhcp_error = None;
    state.next_dhcp = now;
}

fn kill_wpa(iface: &str, state: &mut IfaceState, run_dir: &Path, now: Instant) {
    if let Some(mut child) = state.wpa_child.take() {
        let _ = child.kill();
        let _ = child.wait();
    }
    let _ = fs::remove_file(wpa::ctrl_path(run_dir, iface));
    state.wpa_started = false;
    state.wpa_backoff = INITIAL_RETRY;
    state.next_wpa = now;
}

pub struct Daemon {
    sys_net: PathBuf,
    socket_path: PathBuf,
    wpa_run_dir: PathBuf,
    wpa_conf: PathBuf,
    listener: UnixListener,
    netlink: Option<NetlinkSocket>,
    states: BTreeMap<String, IfaceState>,
    wpa_binary: Option<PathBuf>,
    wpa_setup_ok: bool,
    assoc_timeout: Duration,
    dhcp_timeout: Duration,
    ctrl_wait: Duration,
}

impl Daemon {
    pub fn new(
        sys_net: PathBuf,
        socket_path: PathBuf,
        wpa_run_dir: PathBuf,
        wpa_conf: PathBuf,
    ) -> io::Result<Self> {
        let listener = bind_control_socket(&socket_path)?;
        let netlink = match NetlinkSocket::open() {
            Ok(sock) => Some(sock),
            Err(e) => {
                eprintln!("kelp-netd: netlink unavailable, using fallback polling: {e}");
                None
            }
        };
        Ok(Self {
            sys_net,
            socket_path,
            wpa_run_dir,
            wpa_conf,
            listener,
            netlink,
            states: BTreeMap::new(),
            wpa_binary: None,
            wpa_setup_ok: false,
            assoc_timeout: CONNECT_ASSOC_TIMEOUT,
            dhcp_timeout: CONNECT_DHCP_TIMEOUT,
            ctrl_wait: CONNECT_CTRL_WAIT,
        })
    }

    fn refresh_wpa(&mut self) {
        let found = wpa::find_wpa_supplicant();
        if found != self.wpa_binary {
            self.wpa_binary = found;
            self.wpa_setup_ok = false;
        }
        if self.wpa_binary.is_some() {
            let was_ok = self.wpa_setup_ok;
            match wpa::ensure_wpa_setup(&self.wpa_run_dir, &self.wpa_conf) {
                Ok(()) => self.wpa_setup_ok = true,
                Err(e) => {
                    self.wpa_setup_ok = false;
                    if was_ok {
                        eprintln!("kelp-netd: cannot prepare wpa_supplicant config: {e}");
                    }
                }
            }
        }
    }

    /// Reap exited DHCP and wpa_supplicant children without blocking.
    fn reap_children(&mut self, now: Instant) {
        for (iface, state) in self.states.iter_mut() {
            if let Some(child) = state.dhcp_child.as_mut() {
                match child.try_wait() {
                    Ok(Some(status)) => {
                        state.dhcp_child = None;
                        if status.success() {
                            state.dhcp = DhcpPhase::Bound;
                            state.dhcp_backoff = INITIAL_RETRY;
                            state.last_dhcp_error = None;
                            state.next_dhcp = now + LEASE_RENEW_AFTER;
                        } else {
                            eprintln!(
                                "kelp-netd: udhcpc on {iface} exited with {status}; retrying"
                            );
                            state.dhcp = DhcpPhase::Retry;
                            state.last_dhcp_error = Some(format!("udhcpc exited with {status}"));
                            state.next_dhcp = now + state.dhcp_backoff;
                            state.dhcp_backoff = next_backoff(state.dhcp_backoff);
                        }
                    }
                    Ok(None) => {}
                    Err(e) => {
                        eprintln!("kelp-netd: try_wait(udhcpc {iface}) failed: {e}");
                        state.dhcp_child = None;
                        state.dhcp = DhcpPhase::Retry;
                        state.last_dhcp_error = Some(format!("udhcpc wait failed: {e}"));
                        state.next_dhcp = now + state.dhcp_backoff;
                        state.dhcp_backoff = next_backoff(state.dhcp_backoff);
                    }
                }
            }

            if let Some(child) = state.wpa_child.as_mut() {
                match child.try_wait() {
                    Ok(Some(status)) => {
                        state.wpa_child = None;
                        eprintln!(
                            "kelp-netd: wpa_supplicant on {iface} exited with {status}; retrying"
                        );
                        state.next_wpa = now + state.wpa_backoff;
                        state.wpa_backoff = next_backoff(state.wpa_backoff);
                    }
                    Ok(None) => {}
                    Err(e) => {
                        eprintln!("kelp-netd: try_wait(wpa_supplicant {iface}) failed: {e}");
                        state.wpa_child = None;
                        state.next_wpa = now + state.wpa_backoff;
                        state.wpa_backoff = next_backoff(state.wpa_backoff);
                    }
                }
            }
        }
    }

    fn needs_reconcile(&self, now: Instant) -> bool {
        let have_wpa = self.wpa_binary.is_some();
        self.states.values().any(|state| {
            let dhcp_due =
                state.dhcp_started && state.dhcp_child.is_none() && now >= state.next_dhcp;
            let wpa_due = have_wpa
                && state.kind == NicKind::Wireless
                && state.wpa_started
                && state.wpa_child.is_none()
                && now >= state.next_wpa;
            dhcp_due || wpa_due
        })
    }

    /// Bring every non-loopback interface up and reconcile DHCP and Wi-Fi.
    fn reconcile(&mut self, now: Instant) {
        self.reap_children(now);
        self.refresh_wpa();

        let names = iface::list_interfaces(&self.sys_net).unwrap_or_default();
        let wpa_run = self.wpa_run_dir.clone();
        let wpa_conf = self.wpa_conf.clone();
        let wpa_bin = self.wpa_binary.clone();
        let wpa_ready = self.wpa_setup_ok;

        // Kill children and flush addresses for unplugged interfaces.
        let stale: Vec<String> = self
            .states
            .keys()
            .filter(|name| names.binary_search(name).is_err())
            .cloned()
            .collect();
        for name in stale {
            if let Some(mut state) = self.states.remove(&name) {
                kill_wpa(&name, &mut state, &wpa_run, now);
                stop_dhcp(&name, &mut state, true, now);
            }
        }

        for iface in &names {
            if !self.states.contains_key(iface) {
                let kind = iface::classify_interface(&self.sys_net, iface);
                eprintln!("kelp-netd: {iface}: {} interface appeared", kind.name());
                self.states
                    .insert(iface.clone(), IfaceState::new(kind, now));
            }

            // Bring every non-loopback NIC administratively up on appearance
            // (and retry if something later sets it down).
            let up = iface::read_flags(&self.sys_net, iface)
                .map(iface::is_link_up)
                .unwrap_or(false);
            if !up {
                match link_up(iface) {
                    Ok(true) => {}
                    Ok(false) => eprintln!("kelp-netd: ip link set {iface} up failed"),
                    Err(e) => eprintln!("kelp-netd: cannot run ip for {iface}: {e}"),
                }
            }

            let kind = iface::classify_interface(&self.sys_net, iface);
            let carrier = iface::read_carrier(&self.sys_net, iface);
            let state = self.states.get_mut(iface).expect("state inserted above");
            if state.kind != kind {
                // Classification changed (unusual); start over cleanly.
                kill_wpa(iface, state, &wpa_run, now);
                stop_dhcp(iface, state, true, now);
                state.kind = kind;
                state.carrier_ever_up = false;
            }
            if carrier == Some(true) {
                state.carrier_ever_up = true;
            }

            // ---- wpa_supplicant supervision (wireless only) ----
            if state.kind == NicKind::Wireless && wpa_bin.is_some() {
                if wpa_ready && state.wpa_child.is_none() && now >= state.next_wpa {
                    let binary = wpa_bin.as_ref().expect("checked above");
                    match wpa::spawn_wpa_supplicant(binary, iface, &wpa_conf, &wpa_run) {
                        Ok(child) => {
                            state.wpa_child = Some(child);
                            state.wpa_started = true;
                        }
                        Err(e) => {
                            eprintln!("kelp-netd: cannot start wpa_supplicant on {iface}: {e}");
                            state.wpa_started = true;
                            state.next_wpa = now + state.wpa_backoff;
                            state.wpa_backoff = next_backoff(state.wpa_backoff);
                        }
                    }
                }
            } else if state.wpa_child.is_some() || state.wpa_started {
                kill_wpa(iface, state, &wpa_run, now);
            }

            // ---- DHCP lifecycle ----
            let eligible = dhcp_should_run(state, carrier);
            if !eligible {
                if state.dhcp_child.is_some()
                    || state.dhcp_started
                    || state.dhcp != DhcpPhase::Inactive
                {
                    stop_dhcp(iface, state, true, now);
                }
                continue;
            }

            // A bound lease is renewed after LEASE_RENEW_AFTER.
            if state.dhcp == DhcpPhase::Bound && now >= state.next_dhcp {
                state.dhcp = DhcpPhase::Inactive;
                state.dhcp_started = false;
                state.next_dhcp = now;
            }

            let want_dhcp = state.dhcp_child.is_none()
                && matches!(state.dhcp, DhcpPhase::Inactive | DhcpPhase::Retry)
                && now >= state.next_dhcp;
            if want_dhcp {
                let metric = state.kind.metric();
                state.dhcp_started = true;
                match spawn_udhcpc(iface, metric) {
                    Ok(child) => {
                        state.dhcp_child = Some(child);
                        state.dhcp = DhcpPhase::Running;
                    }
                    Err(e) => {
                        eprintln!("kelp-netd: cannot start udhcpc on {iface}: {e}");
                        state.dhcp = DhcpPhase::Retry;
                        state.last_dhcp_error = Some(format!("cannot run udhcpc: {e}"));
                        state.next_dhcp = now + state.dhcp_backoff;
                        state.dhcp_backoff = next_backoff(state.dhcp_backoff);
                    }
                }
            }
        }
    }

    fn status_rows(&self) -> Vec<StatusRow> {
        let mut rows = Vec::new();
        for (iface, state) in &self.states {
            let carrier = iface::read_carrier(&self.sys_net, iface);
            let carrier_text = match carrier {
                Some(true) => "1",
                Some(false) => "0",
                None => "unknown",
            };
            let dhcp = match state.dhcp {
                DhcpPhase::Running => "running",
                DhcpPhase::Bound => "bound",
                DhcpPhase::Retry => "retry",
                DhcpPhase::Inactive => {
                    if dhcp_should_run(state, carrier) {
                        "inactive"
                    } else {
                        "waiting"
                    }
                }
            };
            let (wpa, ssid) = if state.kind == NicKind::Wireless {
                if self.wpa_binary.is_none() {
                    ("unavailable".to_string(), String::new())
                } else if let Some(status) = self.query_wpa_status(iface, state) {
                    (
                        status.wpa_state.unwrap_or_else(|| "running".into()),
                        status.ssid.unwrap_or_default(),
                    )
                } else if state.wpa_child.is_some() {
                    ("starting".to_string(), String::new())
                } else {
                    ("stopped".to_string(), String::new())
                }
            } else {
                ("-".to_string(), String::new())
            };
            rows.push(StatusRow {
                interface: iface.clone(),
                kind: state.kind.name().to_string(),
                carrier: carrier_text.to_string(),
                metric: state.kind.metric(),
                dhcp: dhcp.to_string(),
                wpa,
                ssid,
            });
        }
        rows
    }

    fn query_wpa_status(&self, iface: &str, state: &IfaceState) -> Option<wpa::WpaStatus> {
        if state.wpa_child.is_none() || !wpa::ctrl_path(&self.wpa_run_dir, iface).exists() {
            return None;
        }
        let ctrl = WpaCtrl::open(&self.wpa_run_dir, iface, Duration::from_millis(300)).ok()?;
        wpa::query_status(&ctrl).ok()
    }

    fn wireless_ifaces(&self) -> Vec<String> {
        self.states
            .iter()
            .filter(|(_, state)| state.kind == NicKind::Wireless)
            .map(|(name, _)| name.clone())
            .collect()
    }

    /// Find a wireless interface and an open wpa_supplicant control socket.
    fn find_wpa_ctrl(&self, timeout: Duration) -> Result<(String, WpaCtrl), String> {
        let wireless = self.wireless_ifaces();
        if wireless.is_empty() {
            return Err("no wireless interface found".into());
        }
        if self.wpa_binary.is_none() {
            return Err(
                "wpa_supplicant is not installed (install the wpa_supplicant package)".into(),
            );
        }
        let mut first_err: Option<String> = None;
        for iface in wireless {
            let path = wpa::ctrl_path(&self.wpa_run_dir, &iface);
            if !path.exists() {
                continue;
            }
            match WpaCtrl::open(&self.wpa_run_dir, &iface, timeout) {
                Ok(ctrl) => return Ok((iface, ctrl)),
                Err(e) => {
                    if first_err.is_none() {
                        first_err =
                            Some(format!("cannot open wpa_supplicant control socket for {iface}: {e}"));
                    }
                }
            }
        }
        if let Some(err) = first_err {
            return Err(err);
        }
        let iface = self
            .wireless_ifaces()
            .into_iter()
            .next()
            .expect("wireless list checked above");
        Err(format!(
            "wpa_supplicant control socket for {iface} is not ready (is wpa_supplicant running?)"
        ))
    }

    /// Drop any existing lease and let the next reconcile start DHCP again.
    fn restart_dhcp(&mut self, iface: &str, now: Instant) {
        if let Some(state) = self.states.get_mut(iface) {
            stop_dhcp(iface, state, true, now);
        }
    }

    fn wait_for_association(
        &mut self,
        iface: &str,
        ctrl: &WpaCtrl,
        ssid: &str,
        timeout: Duration,
    ) -> Result<(), String> {
        let deadline = Instant::now() + timeout;
        let mut last_state = String::from("UNKNOWN");
        let mut last_error = String::new();
        loop {
            if SHUTDOWN.load(Ordering::Relaxed) {
                return Err("daemon is shutting down".into());
            }
            match wpa::query_status(ctrl) {
                Ok(status) => {
                    last_error.clear();
                    let state = status
                        .wpa_state
                        .clone()
                        .unwrap_or_else(|| "UNKNOWN".into());
                    if state == "COMPLETED" {
                        match status.ssid.as_deref() {
                            Some(got) if got == ssid => return Ok(()),
                            Some(got) if !got.is_empty() => {
                                return Err(format!(
                                    "associated with '{got}' instead of '{ssid}'"
                                ));
                            }
                            _ => return Ok(()),
                        }
                    }
                    last_state = state;
                }
                Err(e) => {
                    last_error = e;
                }
            }
            let now = Instant::now();
            if now >= deadline {
                let detail = if last_error.is_empty() {
                    format!("wpa_state={last_state}")
                } else {
                    format!("no reply from wpa_supplicant: {last_error}")
                };
                return Err(format!(
                    "association with '{ssid}' timed out after {}s ({detail}); check the passphrase and signal",
                    timeout.as_secs()
                ));
            }
            self.reap_children(now);
            if let Some(state) = self.states.get(iface) {
                if state.wpa_child.is_none() {
                    return Err(format!(
                        "wpa_supplicant exited while associating with '{ssid}'"
                    ));
                }
            }
            thread::sleep(CONNECT_POLL.min(deadline.saturating_duration_since(Instant::now())));
        }
    }

    fn wait_for_dhcp(&mut self, iface: &str, ssid: &str, timeout: Duration) -> Result<(), String> {
        let deadline = Instant::now() + timeout;
        loop {
            if SHUTDOWN.load(Ordering::Relaxed) {
                return Err("daemon is shutting down".into());
            }
            let now = Instant::now();
            self.reconcile(now);
            let (phase, last_error) = match self.states.get(iface) {
                Some(state) => (state.dhcp, state.last_dhcp_error.clone()),
                None => {
                    return Err(format!(
                        "interface {iface} disappeared while connecting to '{ssid}'"
                    ))
                }
            };
            if phase == DhcpPhase::Bound {
                return Ok(());
            }
            let now = Instant::now();
            if now >= deadline {
                let detail = match last_error {
                    Some(err) => err,
                    None => match phase {
                        DhcpPhase::Running => "udhcpc is still running".into(),
                        DhcpPhase::Retry => "udhcpc failed".into(),
                        DhcpPhase::Inactive => "DHCP did not start (no carrier?)".into(),
                        DhcpPhase::Bound => unreachable!(),
                    },
                };
                return Err(format!(
                    "associated with '{ssid}' but DHCP on {iface} timed out after {}s ({detail})",
                    timeout.as_secs()
                ));
            }
            thread::sleep(CONNECT_POLL.min(deadline.saturating_duration_since(Instant::now())));
        }
    }

    /// One-command connect: validate credentials, bring the link up, wait for
    /// WPA association, then wait for a DHCP lease (which installs the
    /// metric-prioritized default route through the udhcpc hook).
    fn connect_flow(&mut self, ssid: &str, psk: &str) -> Result<String, String> {
        wpa::validate_ssid(ssid)?;
        wpa::validate_psk(psk)?;

        // Wait briefly for a freshly started supplicant control socket.
        let ctrl_deadline = Instant::now() + self.ctrl_wait;
        let (iface, ctrl) = loop {
            self.reconcile(Instant::now());
            match self.find_wpa_ctrl(Duration::from_millis(500)) {
                Ok(found) => break found,
                Err(e) => {
                    let permanent = self.wireless_ifaces().is_empty() || self.wpa_binary.is_none();
                    if permanent || Instant::now() >= ctrl_deadline {
                        return Err(e);
                    }
                    thread::sleep(CONNECT_POLL);
                }
            }
        };

        if !iface::read_flags(&self.sys_net, &iface)
            .map(iface::is_link_up)
            .unwrap_or(false)
        {
            let _ = link_up(&iface);
        }

        wpa::connect_wifi(&ctrl, ssid, psk)?;
        self.wait_for_association(&iface, &ctrl, ssid, self.assoc_timeout)?;

        // Association is up: drop any stale lease and run DHCP with this
        // interface's metric, then wait for the lease before reporting OK.
        self.restart_dhcp(&iface, Instant::now());
        self.wait_for_dhcp(&iface, ssid, self.dhcp_timeout)?;
        Ok("OK\n".to_string())
    }

    fn handle_request(&mut self, request: Request) -> Result<String, String> {
        match request {
            Request::Status => Ok(protocol::format_status(&self.status_rows())),
            Request::Scan => {
                let (_, ctrl) = self.find_wpa_ctrl(Duration::from_secs(2))?;
                let entries = wpa::scan_wifi(&ctrl)?;
                Ok(protocol::format_scan(&entries))
            }
            Request::Connect { ssid, psk } => self.connect_flow(&ssid, &psk),
            Request::Disconnect => {
                let (iface, ctrl) = self.find_wpa_ctrl(Duration::from_secs(2))?;
                wpa::disconnect_wifi(&ctrl)?;
                self.restart_dhcp(&iface, Instant::now());
                Ok("OK\n".to_string())
            }
            Request::Forget { id } => {
                let (_, ctrl) = self.find_wpa_ctrl(Duration::from_secs(2))?;
                wpa::forget_network(&ctrl, id)?;
                Ok("OK\n".to_string())
            }
        }
    }

    fn serve_client(&mut self, mut stream: UnixStream) -> io::Result<()> {
        let _ = stream.set_read_timeout(Some(Duration::from_secs(10)));
        let _ = stream.set_write_timeout(Some(Duration::from_secs(10)));
        let mut raw = Vec::new();
        let mut buf = [0u8; 512];
        while raw.len() <= 4096 {
            let room = (4097 - raw.len()).min(buf.len());
            let n = match stream.read(&mut buf[..room]) {
                Ok(0) => break,
                Ok(n) => n,
                Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
                Err(e) => return Err(e),
            };
            raw.extend_from_slice(&buf[..n]);
            if raw.contains(&b'\n') || raw.len() > 4096 {
                break;
            }
        }
        let response = if raw.len() > 4096 {
            protocol::format_error("request too large")
        } else {
            match String::from_utf8(raw) {
                Ok(text) => match protocol::parse_request(&text) {
                    Ok(request) => {
                        self.reconcile(Instant::now());
                        match self.handle_request(request) {
                            Ok(response) => response,
                            Err(message) => protocol::format_error(&message),
                        }
                    }
                    Err(message) => protocol::format_error(&message),
                },
                Err(_) => protocol::format_error("request is not valid UTF-8"),
            }
        };
        stream.write_all(response.as_bytes())?;
        let _ = stream.flush();
        Ok(())
    }

    fn accept_clients(&mut self) {
        loop {
            match self.listener.accept() {
                Ok((stream, _addr)) => {
                    let _ = stream.set_nonblocking(false);
                    if let Err(e) = self.serve_client(stream) {
                        if e.kind() != io::ErrorKind::BrokenPipe
                            && e.kind() != io::ErrorKind::ConnectionReset
                        {
                            eprintln!("kelp-netd: client error: {e}");
                        }
                    }
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => break,
                Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
                Err(e) => {
                    eprintln!("kelp-netd: accept failed: {e}");
                    break;
                }
            }
            if SHUTDOWN.load(Ordering::Relaxed) {
                break;
            }
        }
    }

    fn shutdown_cleanup(&mut self) {
        let now = Instant::now();
        let wpa_run = self.wpa_run_dir.clone();
        let names: Vec<String> = self.states.keys().cloned().collect();
        for name in names {
            if let Some(mut state) = self.states.remove(&name) {
                kill_wpa(&name, &mut state, &wpa_run, now);
                if let Some(mut child) = state.dhcp_child.take() {
                    let _ = child.kill();
                    let _ = child.wait();
                }
            }
        }
        let _ = fs::remove_file(&self.socket_path);
    }

    pub fn run(mut self) -> io::Result<()> {
        self.reconcile(Instant::now());
        let mut next_tick = Instant::now() + FALLBACK_TICK;
        while !SHUTDOWN.load(Ordering::Relaxed) {
            let listener_fd = self.listener.as_raw_fd();
            let mut fds = Vec::with_capacity(2);
            fds.push(PollFd {
                fd: listener_fd,
                events: netlink::POLLIN,
                revents: 0,
            });
            if let Some(netlink) = &self.netlink {
                fds.push(PollFd {
                    fd: netlink.raw_fd(),
                    events: netlink::POLLIN,
                    revents: 0,
                });
            }
            match netlink::poll_fds(&mut fds, Some(POLL_SLICE)) {
                Ok(_) => {}
                Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
                Err(e) => {
                    eprintln!("kelp-netd: poll failed: {e}");
                    thread::sleep(POLL_SLICE);
                    continue;
                }
            }
            if SHUTDOWN.load(Ordering::Relaxed) {
                break;
            }

            if fds[0].revents & netlink::POLLIN != 0 {
                self.accept_clients();
            }

            let mut got_link_event = false;
            if fds.len() > 1 && fds[1].revents & (netlink::POLLIN | netlink::POLLERR | netlink::POLLHUP) != 0 {
                if let Some(netlink) = &self.netlink {
                    match netlink.drain_events() {
                        Ok(events) => {
                            if events
                                .iter()
                                .any(|event| matches!(event.kind, LinkEventKind::New | LinkEventKind::Del))
                            {
                                got_link_event = true;
                            }
                        }
                        Err(e) => eprintln!("kelp-netd: netlink read failed: {e}"),
                    }
                }
            }

            let now = Instant::now();
            if got_link_event || now >= next_tick || self.needs_reconcile(now) {
                self.reconcile(now);
                next_tick = now + FALLBACK_TICK;
            } else {
                self.reap_children(now);
            }
        }
        self.shutdown_cleanup();
        Ok(())
    }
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
            } else {
                return Err(io::Error::new(
                    io::ErrorKind::AlreadyExists,
                    "control socket path exists and is not a socket or file",
                ));
            }
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => {}
        Err(err) => return Err(err),
    }
    let listener = UnixListener::bind(path)?;
    let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o600));
    listener.set_nonblocking(true)?;
    Ok(listener)
}

fn env_path(name: &str, default: &str) -> PathBuf {
    match env::var_os(name) {
        Some(value) if !value.is_empty() => PathBuf::from(value),
        _ => PathBuf::from(default),
    }
}

/// Entry point for the `kelp-netd` binary.
pub fn run() -> i32 {
    install_signal_handlers();
    let paths = DaemonPaths {
        sys_net: env_path("KELP_NET_SYS", SYS_CLASS_NET),
        control_socket: env_path("KELP_NET_SOCK", CONTROL_SOCKET),
        wpa_run_dir: env_path("KELP_NET_WPA_RUN", WPA_RUN_DIR),
        wpa_conf: env_path("KELP_NET_WPA_CONF", WPA_CONF),
    };
    let daemon = match Daemon::new(
        paths.sys_net.clone(),
        paths.control_socket.clone(),
        paths.wpa_run_dir.clone(),
        paths.wpa_conf.clone(),
    ) {
        Ok(daemon) => daemon,
        Err(err) => {
            eprintln!(
                "kelp-netd: cannot listen on {}: {err}",
                paths.control_socket.display()
            );
            return 1;
        }
    };
    match daemon.run() {
        Ok(()) => 0,
        Err(err) => {
            eprintln!("kelp-netd: {err}");
            1
        }
    }
}

/// Run the daemon loop with explicit paths (used by unit tests).
pub fn run_with_paths(paths: DaemonPaths) -> i32 {
    install_signal_handlers();
    match Daemon::new(
        paths.sys_net,
        paths.control_socket,
        paths.wpa_run_dir,
        paths.wpa_conf,
    ) {
        Ok(daemon) => match daemon.run() {
            Ok(()) => 0,
            Err(err) => {
                eprintln!("kelp-netd: {err}");
                1
            }
        },
        Err(err) => {
            eprintln!("kelp-netd: {err}");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testutil::TempDir;

    fn test_daemon(tmp: &TempDir) -> Daemon {
        let sys_net = tmp.path().join("sys");
        fs::create_dir_all(&sys_net).unwrap();
        Daemon::new(
            sys_net,
            tmp.path().join("run/control.sock"),
            tmp.path().join("run/wpa"),
            tmp.path().join("run/wpa.conf"),
        )
        .unwrap()
    }

    #[test]
    fn backoff_is_capped() {
        let mut delay = INITIAL_RETRY;
        assert_eq!(delay, Duration::from_secs(1));
        delay = next_backoff(delay);
        assert_eq!(delay, Duration::from_secs(2));
        delay = next_backoff(delay);
        assert_eq!(delay, Duration::from_secs(4));
        delay = next_backoff(delay);
        assert_eq!(delay, Duration::from_secs(8));
        delay = next_backoff(delay);
        assert_eq!(delay, MAX_RETRY);
        assert_eq!(next_backoff(delay), MAX_RETRY);
    }

    #[test]
    fn usb_tethering_starts_without_carrier_and_flushes_on_drop() {
        let now = Instant::now();
        let mut usb = IfaceState::new(NicKind::UsbTethering, now);
        assert!(dhcp_should_run(&usb, None));
        assert!(dhcp_should_run(&usb, Some(false)));
        // Once carrier has been seen up, a drop means the tether disconnected.
        usb.carrier_ever_up = true;
        assert!(dhcp_should_run(&usb, None));
        assert!(!dhcp_should_run(&usb, Some(false)));
        assert!(dhcp_should_run(&usb, Some(true)));

        let wired = IfaceState::new(NicKind::Wired, now);
        assert!(!dhcp_should_run(&wired, None));
        assert!(!dhcp_should_run(&wired, Some(false)));
        assert!(dhcp_should_run(&wired, Some(true)));

        let wifi = IfaceState::new(NicKind::Wireless, now);
        assert!(!dhcp_should_run(&wifi, Some(false)));
        assert!(dhcp_should_run(&wifi, Some(true)));
    }

    #[test]
    fn status_reports_sysfs_interfaces_without_wpa() {
        let tmp = TempDir::new("daemon-status");
        let mut daemon = test_daemon(&tmp);
        let sys_net = daemon.sys_net.clone();
        fs::create_dir_all(sys_net.join("eth0")).unwrap();
        fs::write(sys_net.join("eth0/carrier"), "1\n").unwrap();
        fs::write(sys_net.join("eth0/flags"), "0x1003\n").unwrap();
        fs::create_dir_all(sys_net.join("usb0")).unwrap();
        fs::write(sys_net.join("usb0/carrier"), "0\n").unwrap();
        fs::create_dir_all(sys_net.join("wlan0/wireless")).unwrap();
        fs::write(sys_net.join("wlan0/carrier"), "0\n").unwrap();

        let now = Instant::now();
        let mut eth = IfaceState::new(NicKind::Wired, now);
        eth.dhcp = DhcpPhase::Bound;
        daemon.states.insert("eth0".into(), eth);
        daemon
            .states
            .insert("usb0".into(), IfaceState::new(NicKind::UsbTethering, now));
        daemon
            .states
            .insert("wlan0".into(), IfaceState::new(NicKind::Wireless, now));

        let rows = daemon.status_rows();
        assert_eq!(rows.len(), 3);

        let eth = rows.iter().find(|r| r.interface == "eth0").unwrap();
        assert_eq!(eth.kind, "wired");
        assert_eq!(eth.carrier, "1");
        assert_eq!(eth.metric, 100);
        assert_eq!(eth.dhcp, "bound");
        assert_eq!(eth.wpa, "-");
        assert!(eth.ssid.is_empty());

        let usb = rows.iter().find(|r| r.interface == "usb0").unwrap();
        assert_eq!(usb.kind, "usb-tethering");
        assert_eq!(usb.metric, 200);
        assert_eq!(usb.dhcp, "inactive");

        let wifi = rows.iter().find(|r| r.interface == "wlan0").unwrap();
        assert_eq!(wifi.kind, "wireless");
        assert_eq!(wifi.metric, 300);
        assert_eq!(wifi.wpa, "unavailable");
        assert!(wifi.ssid.is_empty());

        let table = protocol::format_status(&rows);
        assert!(table.contains("eth0\twired\t1\t100\tbound\t-\t-\n"));
        assert!(table.contains("usb0\tusb-tethering\t0\t200\tinactive\t-\t-\n"));
        assert!(table.contains("wlan0\twireless\t0\t300\twaiting\tunavailable\t-\n"));
    }

    #[test]
    fn control_socket_handles_a_status_request() {
        let tmp = TempDir::new("daemon-control");
        let mut daemon = test_daemon(&tmp);
        let (mut client, server) = UnixStream::pair().unwrap();
        let reader = thread::spawn(move || {
            client.write_all(b"STATUS\n").unwrap();
            client.shutdown(std::net::Shutdown::Write).unwrap();
            let mut response = String::new();
            client.read_to_string(&mut response).unwrap();
            response
        });
        daemon.serve_client(server).unwrap();
        let response = reader.join().unwrap();
        assert_eq!(response, format!("{}\n", protocol::STATUS_HEADER));
    }

    #[test]
    fn connect_validates_credentials_before_touching_the_system() {
        let tmp = TempDir::new("daemon-validate");
        let mut daemon = test_daemon(&tmp);
        let err = daemon
            .handle_request(Request::Connect {
                ssid: "Home".into(),
                psk: "short".into(),
            })
            .unwrap_err();
        assert!(err.contains("passphrase must be 8-63 characters"), "{err}");
        let err = daemon
            .handle_request(Request::Connect {
                ssid: "".into(),
                psk: "".into(),
            })
            .unwrap_err();
        assert!(err.contains("SSID must not be empty"), "{err}");
    }

    #[test]
    fn control_socket_reports_errors_without_wireless() {
        let tmp = TempDir::new("daemon-nowifi");
        let mut daemon = test_daemon(&tmp);
        let (mut client, server) = UnixStream::pair().unwrap();
        let reader = thread::spawn(move || {
            client.write_all(b"SCAN\n").unwrap();
            client.shutdown(std::net::Shutdown::Write).unwrap();
            let mut response = String::new();
            client.read_to_string(&mut response).unwrap();
            response
        });
        daemon.serve_client(server).unwrap();
        assert_eq!(reader.join().unwrap(), "ERR no wireless interface found\n");
    }

    #[test]
    fn control_socket_rejects_malformed_requests() {
        let tmp = TempDir::new("daemon-bad");
        let mut daemon = test_daemon(&tmp);
        let (mut client, server) = UnixStream::pair().unwrap();
        let reader = thread::spawn(move || {
            client.write_all(b"BOGUS\n").unwrap();
            client.shutdown(std::net::Shutdown::Write).unwrap();
            let mut response = String::new();
            client.read_to_string(&mut response).unwrap();
            response
        });
        daemon.serve_client(server).unwrap();
        assert!(reader.join().unwrap().starts_with("ERR unknown command"));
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
