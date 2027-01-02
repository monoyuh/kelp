//! End-to-end daemon tests using a fake sysfs tree and fake command tools.
//!
//! These spawn the real `kelp-netd` binary with `KELP_NET_*` path overrides
//! and exercise link-up, DHCP lifecycle and metrics, flush on carrier loss or
//! unplug, optional wpa_supplicant supervision, and the one-command CONNECT
//! flow (associate, then DHCP with the wireless metric).

use std::fs;
use std::io::{Read, Write};
use std::net::Shutdown;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixDatagram, UnixStream};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};

const DEFAULT_PATH: &str = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";

extern "C" {
    fn kill(pid: i32, sig: i32) -> i32;
}

struct Harness {
    dir: PathBuf,
    sys: PathBuf,
    socket: PathBuf,
    log: PathBuf,
    hook: PathBuf,
    daemon: Option<Child>,
}

impl Harness {
    fn new(label: &str) -> Self {
        let id = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!(
            "kelp-netd-e2e-{}-{}-{}",
            std::process::id(),
            label,
            id
        ));
        let _ = fs::remove_dir_all(&dir);
        let sys = dir.join("sys");
        let bin = dir.join("bin");
        let run = dir.join("run");
        fs::create_dir_all(&sys).unwrap();
        fs::create_dir_all(&bin).unwrap();
        fs::create_dir_all(&run).unwrap();

        let hook = dir.join("hook.sh");
        fs::write(
            &hook,
            "#!/bin/sh\n\
             echo \"hook $1 interface=${interface:-}\" >> \"$KELP_NET_TEST_LOG\"\n\
             exit 0\n",
        )
        .unwrap();

        let ip = bin.join("ip");
        fs::write(
            &ip,
            "#!/bin/sh\n\
             echo \"ip $*\" >> \"$KELP_NET_TEST_LOG\"\n\
             if [ \"$1\" = link ] && [ \"$2\" = set ] && [ \"$4\" = up ]; then\n\
                 if [ -n \"$KELP_NET_SYS\" ] && [ -d \"$KELP_NET_SYS/$3\" ]; then\n\
                     echo 0x1003 > \"$KELP_NET_SYS/$3/flags\"\n\
                 fi\n\
             fi\n\
             exit 0\n",
        )
        .unwrap();
        let udhcpc = bin.join("udhcpc");
        fs::write(
            &udhcpc,
            "#!/bin/sh\n\
             echo \"udhcpc $* IF_METRIC=${IF_METRIC:-}\" >> \"$KELP_NET_TEST_LOG\"\n\
             if [ \"$2\" = slow0 ]; then\n\
                 echo $$ > \"$KELP_NET_TEST_PID\"\n\
                 exec sleep 30\n\
             fi\n\
             exit 0\n",
        )
        .unwrap();
        let wpa = bin.join("wpa_supplicant");
        fs::write(
            &wpa,
            "#!/bin/sh\n\
             echo \"wpa_supplicant $*\" >> \"$KELP_NET_TEST_LOG\"\n\
             echo $$ > \"$KELP_NET_TEST_WPA_PID\"\n\
             exec sleep 30\n",
        )
        .unwrap();
        for path in [&hook, &ip, &udhcpc, &wpa] {
            fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
        }

        // e1000-like wired NIC with carrier up but administratively down.
        fs::create_dir_all(sys.join("eth0")).unwrap();
        fs::write(sys.join("eth0/carrier"), "1\n").unwrap();
        fs::write(sys.join("eth0/flags"), "0x1002\n").unwrap();
        // USB tether with no carrier file at all: must start immediately.
        fs::create_dir_all(sys.join("usb0")).unwrap();
        fs::write(sys.join("usb0/flags"), "0x1002\n").unwrap();
        // Wired NIC whose fake udhcpc stays running until killed.
        fs::create_dir_all(sys.join("slow0")).unwrap();
        fs::write(sys.join("slow0/carrier"), "1\n").unwrap();
        fs::write(sys.join("slow0/flags"), "0x1002\n").unwrap();

        Self {
            dir: dir.clone(),
            sys,
            socket: run.join("kelp-net.sock"),
            log: dir.join("commands.log"),
            hook,
            daemon: None,
        }
    }

    fn start(&mut self) {
        let tool_path = format!("{}:{DEFAULT_PATH}", self.dir.join("bin").display());
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_kelp-netd"));
        cmd.env_clear()
            .env("PATH", &tool_path)
            .env("KELP_NET_PATH", &tool_path)
            .env("KELP_NET_SYS", &self.sys)
            .env("KELP_NET_SOCK", &self.socket)
            .env("KELP_NET_WPA_RUN", self.dir.join("run/wpa"))
            .env("KELP_NET_WPA_CONF", self.dir.join("run/wpa.conf"))
            .env("KELP_NET_HOOK_SCRIPT", &self.hook)
            .env("KELP_NET_TEST_LOG", &self.log)
            .env("KELP_NET_TEST_PID", self.dir.join("udhcpc.pid"))
            .env("KELP_NET_TEST_WPA_PID", self.dir.join("wpa.pid"))
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        if let Some(ld) = std::env::var_os("LD_LIBRARY_PATH") {
            cmd.env("LD_LIBRARY_PATH", ld);
        }
        self.daemon = Some(cmd.spawn().expect("spawn kelp-netd"));
    }

    fn log_text(&self) -> String {
        fs::read_to_string(&self.log).unwrap_or_default()
    }

    fn request(&self, request: &str) -> String {
        control_request(&self.socket, request)
    }

    fn status(&self) -> String {
        self.request("STATUS\n")
    }
}

impl Drop for Harness {
    fn drop(&mut self) {
        if let Some(mut child) = self.daemon.take() {
            // Give the daemon a chance to tear down DHCP/WPA children itself.
            unsafe {
                kill(child.id() as i32, 15);
            }
            let deadline = Instant::now() + Duration::from_secs(2);
            let mut exited = false;
            while Instant::now() < deadline {
                if let Ok(Some(_)) = child.try_wait() {
                    exited = true;
                    break;
                }
                thread::sleep(Duration::from_millis(20));
            }
            if !exited {
                let _ = child.kill();
            }
            let _ = child.wait();
        }
        for name in ["wpa.pid", "udhcpc.pid"] {
            if let Ok(text) = fs::read_to_string(self.dir.join(name)) {
                if let Ok(pid) = text.trim().parse::<i32>() {
                    unsafe {
                        kill(pid, 9);
                    }
                }
            }
        }
        let _ = fs::remove_dir_all(&self.dir);
    }
}

fn control_request(socket: &Path, request: &str) -> String {
    let mut stream = match UnixStream::connect(socket) {
        Ok(stream) => stream,
        Err(_) => return String::new(),
    };
    let _ = stream.set_read_timeout(Some(Duration::from_secs(25)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));
    if stream.write_all(request.as_bytes()).is_err() {
        return String::new();
    }
    let _ = stream.shutdown(Shutdown::Write);
    let mut response = String::new();
    let _ = stream.read_to_string(&mut response);
    response
}

fn wait_until(timeout: Duration, mut check: impl FnMut() -> bool) -> bool {
    let deadline = Instant::now() + timeout;
    loop {
        if check() {
            return true;
        }
        if Instant::now() >= deadline {
            return false;
        }
        thread::sleep(Duration::from_millis(50));
    }
}

fn wait_for_status(h: &Harness, needle: &str, timeout: Duration) -> bool {
    let mut last = String::new();
    let ok = wait_until(timeout, || {
        let status = h.status();
        if !status.is_empty() {
            last = status.clone();
        }
        status.contains(needle)
    });
    if !ok {
        eprintln!(
            "needle: {needle:?}\nlast status:\n{last:?}\ncommand log:\n{}",
            h.log_text()
        );
    }
    ok
}

fn wait_for_pid_file(path: &Path, timeout: Duration) -> Option<u32> {
    let mut pid = None;
    wait_until(timeout, || {
        if let Ok(text) = fs::read_to_string(path) {
            if let Ok(value) = text.trim().parse::<u32>() {
                pid = Some(value);
                return true;
            }
        }
        false
    });
    pid
}

fn process_alive(pid: u32) -> bool {
    Path::new(&format!("/proc/{pid}")).exists()
}

#[test]
fn daemon_manages_wired_and_usb_dhcp_and_status_cli() {
    let mut h = Harness::new("wired-usb");
    h.start();

    let expected_eth = "eth0\twired\t1\t100\tbound\t-\t-";
    let expected_usb = "usb0\tusb-tethering\tunknown\t200\tbound\t-\t-";
    assert!(
        wait_for_status(&h, expected_eth, Duration::from_secs(5)),
        "eth0 did not reach wired bound state"
    );
    assert!(
        wait_for_status(&h, expected_usb, Duration::from_secs(5)),
        "usb0 did not reach usb-tethering bound state without carrier"
    );

    let hook = h.hook.display().to_string();
    let log = h.log_text();
    assert!(
        log.contains("ip link set eth0 up"),
        "missing eth0 link-up: {log}"
    );
    assert!(
        log.contains("ip link set usb0 up"),
        "missing usb0 link-up: {log}"
    );
    assert!(
        log.contains(&format!(
            "udhcpc -i eth0 -f -q -s {hook} IF_METRIC=100"
        )),
        "missing wired udhcpc invocation: {log}"
    );
    assert!(
        log.contains(&format!(
            "udhcpc -i usb0 -f -q -s {hook} IF_METRIC=200"
        )),
        "missing USB tethering udhcpc invocation: {log}"
    );

    // The CLI binary talks to the same socket.
    let out = Command::new(env!("CARGO_BIN_EXE_kelp-net"))
        .arg("status")
        .env("KELP_NET_SOCK", &h.socket)
        .env("KELP_NET_SOCKET", &h.socket)
        .output()
        .expect("run kelp-net");
    assert!(out.status.success());
    let stdout = String::from_utf8_lossy(&out.stdout);
    assert!(stdout.contains("interface\ttype\tcarrier\tmetric\tdhcp\twpa\tssid"));
    assert!(stdout.contains(expected_eth), "CLI status:\n{stdout}");
    assert!(stdout.contains(expected_usb), "CLI status:\n{stdout}");

    // A long-running udhcpc reports "running" and is killed on unplug.
    assert!(
        wait_for_status(
            &h,
            "slow0\twired\t1\t100\trunning\t-\t-",
            Duration::from_secs(5)
        ),
        "slow0 did not enter running DHCP state"
    );
    let udhcpc_pid = wait_for_pid_file(&h.dir.join("udhcpc.pid"), Duration::from_secs(3))
        .expect("fake udhcpc for slow0 did not record its pid");

    // Wired carrier loss flushes eth0; unplugging usb0/slow0 kills and flushes.
    fs::write(h.sys.join("eth0/carrier"), "0\n").unwrap();
    fs::remove_dir_all(h.sys.join("usb0")).unwrap();
    fs::remove_dir_all(h.sys.join("slow0")).unwrap();
    assert!(
        wait_until(Duration::from_secs(6), || {
            let log = h.log_text();
            let status = h.status();
            log.contains("ip addr flush dev eth0")
                && log.contains("hook deconfig interface=eth0")
                && log.contains("ip addr flush dev usb0")
                && log.contains("hook deconfig interface=usb0")
                && log.contains("ip addr flush dev slow0")
                && !status.contains("usb0\t")
                && !status.contains("slow0\t")
                && !process_alive(udhcpc_pid)
                && status.contains("eth0\twired\t0\t100\twaiting\t-\t-")
        }),
        "carrier loss/unplug did not kill/flush interfaces; status:\n{}\nlog:\n{}",
        h.status(),
        h.log_text()
    );

    // Carrier returns: DHCP is attempted again with the wired metric.
    fs::write(h.sys.join("eth0/carrier"), "1\n").unwrap();
    assert!(
        wait_for_status(&h, expected_eth, Duration::from_secs(6)),
        "eth0 did not reconnect after carrier returned"
    );
    let count = h
        .log_text()
        .lines()
        .filter(|line| line.starts_with("udhcpc -i eth0 "))
        .count();
    assert!(count >= 2, "expected a second eth0 DHCP attempt: {count}");
}

#[test]
fn daemon_flushes_usb_tethering_on_carrier_loss_and_reconnects() {
    let mut h = Harness::new("usb-carrier");
    fs::write(h.sys.join("usb0/carrier"), "1\n").unwrap();
    h.start();

    let expected_usb = "usb0\tusb-tethering\t1\t200\tbound\t-\t-";
    assert!(
        wait_for_status(&h, expected_usb, Duration::from_secs(5)),
        "usb0 did not reach bound state with carrier up"
    );

    // Carrier drops after the tether had been up: disconnect and flush.
    fs::write(h.sys.join("usb0/carrier"), "0\n").unwrap();
    assert!(
        wait_until(Duration::from_secs(6), || {
            let status = h.status();
            let log = h.log_text();
            log.contains("ip addr flush dev usb0")
                && log.contains("hook deconfig interface=usb0")
                && status.contains("usb0\tusb-tethering\t0\t200\twaiting\t-\t-")
        }),
        "USB tether carrier loss did not flush; status:\n{}\nlog:\n{}",
        h.status(),
        h.log_text()
    );

    // Carrier returns: DHCP runs again with the USB tethering metric.
    fs::write(h.sys.join("usb0/carrier"), "1\n").unwrap();
    assert!(
        wait_for_status(&h, expected_usb, Duration::from_secs(6)),
        "usb0 did not reconnect after carrier returned"
    );
    let attempts = h
        .log_text()
        .lines()
        .filter(|line| line.starts_with("udhcpc -i usb0 "))
        .count();
    assert!(
        attempts >= 2,
        "expected a second usb0 DHCP attempt after carrier returned: {attempts}"
    );
}

#[test]
fn daemon_supervises_wpa_supplicant_and_wireless_dhcp() {
    let mut h = Harness::new("wireless");
    // A wireless interface (phy80211) with carrier up.
    let wlan = h.sys.join("wlan0");
    fs::create_dir_all(wlan.join("wireless")).unwrap();
    fs::write(wlan.join("carrier"), "1\n").unwrap();
    fs::write(wlan.join("flags"), "0x1002\n").unwrap();
    h.start();

    let conf = h.dir.join("run/wpa.conf");
    let run_dir = h.dir.join("run/wpa");
    assert!(
        wait_for_status(
            &h,
            "wlan0\twireless\t1\t300\tbound\tstarting\t-",
            Duration::from_secs(5)
        ),
        "wireless status not ready:\n{}\nlog:\n{}",
        h.status(),
        h.log_text()
    );

    // The daemon auto-created the default config with mode 0600 and started
    // the supplicant with -C /run/wpa_supplicant.
    let conf_text = fs::read_to_string(&conf).expect("wpa config was not created");
    assert!(conf_text.contains("ctrl_interface="));
    assert!(conf_text.contains("update_config=1"));
    let mode = fs::metadata(&conf).unwrap().permissions().mode() & 0o777;
    assert_eq!(mode, 0o600);
    let log = h.log_text();
    let expected_wpa = format!(
        "wpa_supplicant -i wlan0 -c {} -C {}",
        conf.display(),
        run_dir.display()
    );
    assert!(
        log.contains(&expected_wpa),
        "missing wpa_supplicant invocation {expected_wpa:?} in:\n{log}"
    );
    let hook = h.hook.display().to_string();
    assert!(
        log.contains(&format!(
            "udhcpc -i wlan0 -f -q -s {hook} IF_METRIC=300"
        )),
        "missing wireless udhcpc invocation in:\n{log}"
    );

    // Daemon-side credential validation errors are reported cleanly.
    let bad = Command::new(env!("CARGO_BIN_EXE_kelp-net"))
        .args(["wifi", "connect", "Home", "short"])
        .env("KELP_NET_SOCK", &h.socket)
        .env("KELP_NET_SOCKET", &h.socket)
        .output()
        .expect("run kelp-net");
    assert_eq!(bad.status.code(), Some(1));
    let stderr = String::from_utf8_lossy(&bad.stderr);
    assert!(
        stderr.contains("passphrase must be 8-63 characters"),
        "unexpected CLI error: {stderr}"
    );

    let wpa_pid = wait_for_pid_file(&h.dir.join("wpa.pid"), Duration::from_secs(3))
        .expect("fake wpa_supplicant did not record its pid");

    // Unplugging the wireless NIC kills wpa_supplicant and flushes the link.
    fs::remove_dir_all(&wlan).unwrap();
    assert!(
        wait_until(Duration::from_secs(6), || {
            let status = h.status();
            let log = h.log_text();
            !status.contains("wlan0\t")
                && log.contains("ip addr flush dev wlan0")
                && log.contains("hook deconfig interface=wlan0")
                && !process_alive(wpa_pid)
        }),
        "wireless unplug cleanup failed; status:\n{}\nlog:\n{}",
        h.status(),
        h.log_text()
    );
}

struct FakeWpa {
    stop: Arc<AtomicBool>,
    handle: Option<thread::JoinHandle<Vec<String>>>,
}

impl FakeWpa {
    fn start(
        socket: PathBuf,
        carrier: PathBuf,
        ssid: &'static str,
        complete_ssid: &'static str,
    ) -> Self {
        if let Some(parent) = socket.parent() {
            fs::create_dir_all(parent).expect("create fake wpa run dir");
        }
        let sock = UnixDatagram::bind(&socket).expect("bind fake wpa socket");
        sock.set_read_timeout(Some(Duration::from_millis(50))).unwrap();
        let stop = Arc::new(AtomicBool::new(false));
        let stop_thread = stop.clone();
        let handle = thread::spawn(move || {
            let mut seen = Vec::new();
            let mut selected = false;
            let mut assoc_polls = 0usize;
            let mut buf = [0u8; 4096];
            while !stop_thread.load(Ordering::Relaxed) {
                let (n, addr) = match sock.recv_from(&mut buf) {
                    Ok(value) => value,
                    Err(e)
                        if e.kind() == std::io::ErrorKind::WouldBlock
                            || e.kind() == std::io::ErrorKind::TimedOut =>
                    {
                        continue
                    }
                    Err(_) => break,
                };
                let cmd = String::from_utf8_lossy(&buf[..n]).into_owned();
                seen.push(cmd.clone());
                let reply = match cmd.as_str() {
                    "ADD_NETWORK" => "1\n".to_string(),
                    "SELECT_NETWORK 1" => {
                        selected = true;
                        assoc_polls = 0;
                        "OK\n".to_string()
                    }
                    "STATUS" => {
                        if !selected {
                            "wpa_state=DISCONNECTED\n".to_string()
                        } else {
                            assoc_polls += 1;
                            if assoc_polls == 1 {
                                format!("ssid={ssid}\nwpa_state=SCANNING\n")
                            } else if assoc_polls == 2 {
                                format!("ssid={ssid}\nwpa_state=ASSOCIATED\n")
                            } else {
                                // Real drivers raise carrier once associated.
                                let _ = fs::write(&carrier, "1\n");
                                format!("ssid={complete_ssid}\nwpa_state=COMPLETED\n")
                            }
                        }
                    }
                    "SCAN" => "OK\n".to_string(),
                    "SCAN_RESULTS" => {
                        "bssid / frequency / signal level / flags / ssid\n\
                         aa:bb:cc:dd:ee:ff\t2412\t-42\t[WPA2-PSK-CCMP][ESS]\tHome Net\n"
                            .to_string()
                    }
                    _ => "OK\n".to_string(),
                };
                if sock.send_to_addr(reply.as_bytes(), &addr).is_err() {
                    break;
                }
            }
            seen
        });
        Self {
            stop,
            handle: Some(handle),
        }
    }

    fn finish(mut self) -> Vec<String> {
        self.stop.store(true, Ordering::Relaxed);
        self.handle.take().unwrap().join().unwrap()
    }
}

impl Drop for FakeWpa {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(handle) = self.handle.take() {
            let _ = handle.join();
        }
    }
}

#[test]
fn connect_associates_waits_for_dhcp_and_reports_status() {
    let mut h = Harness::new("wireless-connect");
    let wlan = h.sys.join("wlan0");
    fs::create_dir_all(wlan.join("wireless")).unwrap();
    // Before association the link has no carrier.
    fs::write(wlan.join("carrier"), "0\n").unwrap();
    fs::write(wlan.join("flags"), "0x1002\n").unwrap();

    let run_dir = h.dir.join("run/wpa");
    let fake = FakeWpa::start(
        run_dir.join("wlan0"),
        wlan.join("carrier"),
        "Home Net",
        "Home Net",
    );
    h.start();

    // Wait until the daemon has started the supplicant and accepted the
    // control socket before sending CONNECT.
    assert!(
        wait_for_status(
            &h,
            "wlan0\twireless\t0\t300\twaiting\tDISCONNECTED\t-",
            Duration::from_secs(5)
        ),
        "wireless interface was not ready before connect:\n{}\nlog:\n{}",
        h.status(),
        h.log_text()
    );

    let response = h.request("CONNECT\tHome Net\tcorrect horse\n");
    assert_eq!(response, "OK\n", "CONNECT response; log:\n{}", h.log_text());

    // DHCP ran only after association raised the carrier, with the wireless
    // metric, and the hook script path was passed to udhcpc.
    let hook = h.hook.display().to_string();
    let log = h.log_text();
    assert!(
        log.contains(&format!(
            "udhcpc -i wlan0 -f -q -s {hook} IF_METRIC=300"
        )),
        "missing wireless DHCP after connect: {log}"
    );
    assert_eq!(
        log.lines()
            .filter(|line| line.starts_with("udhcpc -i wlan0 "))
            .count(),
        1,
        "DHCP must start only after association:\n{log}"
    );
    assert!(
        wait_for_status(
            &h,
            "wlan0\twireless\t1\t300\tbound\tCOMPLETED\tHome Net",
            Duration::from_secs(5)
        ),
        "status after connect:\n{}\nlog:\n{}",
        h.status(),
        h.log_text()
    );

    // SCAN over the same control socket still works.
    let scan = h.request("SCAN\n");
    assert!(scan.starts_with("SSID\tBSSID\tSIGNAL\tFLAGS\tFREQUENCY\n"));
    assert!(scan.contains("Home Net\taa:bb:cc:dd:ee:ff\t-42"), "{scan}");

    let commands = fake.finish();
    let select = commands
        .iter()
        .position(|cmd| cmd == "SELECT_NETWORK 1")
        .expect("SELECT_NETWORK was not sent");
    let statuses = commands.iter().filter(|cmd| *cmd == "STATUS").count();
    assert!(
        statuses >= 3,
        "expected association polling through SCANNING/ASSOCIATED/COMPLETED, saw {statuses}: {commands:?}"
    );
    assert!(commands.iter().any(|cmd| cmd == "SET_NETWORK 1 ieee80211w 1"));
    assert!(commands
        .iter()
        .any(|cmd| cmd == "SET_NETWORK 1 key_mgmt WPA-PSK SAE"));
    assert!(commands
        .iter()
        .any(|cmd| cmd == "SET_NETWORK 1 psk \"correct horse\""));
    assert!(select < commands.len());
}

#[test]
fn connect_reports_association_and_credential_errors() {
    let mut h = Harness::new("wireless-errors");
    let wlan = h.sys.join("wlan0");
    fs::create_dir_all(wlan.join("wireless")).unwrap();
    fs::write(wlan.join("carrier"), "0\n").unwrap();
    fs::write(wlan.join("flags"), "0x1002\n").unwrap();
    let run_dir = h.dir.join("run/wpa");
    let fake = FakeWpa::start(
        run_dir.join("wlan0"),
        wlan.join("carrier"),
        "Other",
        "Other",
    );
    h.start();

    assert!(
        wait_for_status(
            &h,
            "wlan0\twireless\t0\t300\twaiting\tDISCONNECTED\t-",
            Duration::from_secs(5)
        ),
        "wireless interface was not ready:\n{}\nlog:\n{}",
        h.status(),
        h.log_text()
    );

    // Credential validation happens inside the daemon before any WPA call.
    let bad = h.request("CONNECT\tHome Net\tshort\n");
    assert_eq!(
        bad,
        "ERR passphrase must be 8-63 characters or 64 hex digits\n"
    );
    let before = fake.finish();
    assert!(
        !before
            .iter()
            .any(|cmd| cmd == "ADD_NETWORK" || cmd.starts_with("SELECT_NETWORK")),
        "invalid credentials must not reach wpa_supplicant: {before:?}"
    );

    // Wrong network: wpa reports COMPLETED for another SSID.
    let mut h2 = Harness::new("wireless-wrong-ssid");
    let wlan2 = h2.sys.join("wlan0");
    fs::create_dir_all(wlan2.join("wireless")).unwrap();
    fs::write(wlan2.join("carrier"), "0\n").unwrap();
    fs::write(wlan2.join("flags"), "0x1002\n").unwrap();
    let run_dir2 = h2.dir.join("run/wpa");
    let fake2 = FakeWpa::start(
        run_dir2.join("wlan0"),
        wlan2.join("carrier"),
        "Other",
        "Other",
    );
    h2.start();
    assert!(
        wait_for_status(
            &h2,
            "wlan0\twireless\t0\t300\twaiting\tDISCONNECTED\t-",
            Duration::from_secs(5)
        ),
        "wireless interface was not ready:\n{}\nlog:\n{}",
        h2.status(),
        h2.log_text()
    );
    let wrong = h2.request("CONNECT\tHome Net\tcorrect horse\n");
    assert_eq!(
        wrong,
        "ERR associated with 'Other' instead of 'Home Net'\n",
        "log:\n{}",
        h2.log_text()
    );
    // CONNECT with the wrong network still drove the association polling.
    let commands = fake2.finish();
    assert!(commands.iter().any(|cmd| cmd == "SELECT_NETWORK 1"));
    assert!(commands.iter().filter(|cmd| *cmd == "STATUS").count() >= 4);
    assert!(!before.is_empty());
}
