//! Optional wpa_supplicant supervision and its Unix-datagram control socket.

use std::collections::BTreeMap;
use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::os::unix::net::UnixDatagram;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use crate::dhcp::{find_in_path, tool_path};

pub const WPA_RUN_DIR: &str = "/run/wpa_supplicant";
pub const WPA_CONF_DIR: &str = "/etc/wpa_supplicant";
pub const WPA_CONF: &str = "/etc/wpa_supplicant/wpa_supplicant.conf";
pub const WPA_DEFAULT_CONFIG: &str =
    "# Created by kelp-netd; managed with `kelp-net wifi connect|forget`.\nctrl_interface=/run/wpa_supplicant\nupdate_config=1\n";

static NEXT_CTRL: AtomicU64 = AtomicU64::new(0);

/// Locate the optional wpa_supplicant binary.
pub fn find_wpa_supplicant() -> Option<PathBuf> {
    find_in_path("wpa_supplicant")
}

/// Create `/run/wpa_supplicant` and a default config file if missing.
/// Existing configs are never overwritten.
pub fn ensure_wpa_setup(run_dir: &Path, conf: &Path) -> io::Result<()> {
    if !run_dir.exists() {
        fs::create_dir_all(run_dir)?;
        let _ = fs::set_permissions(run_dir, fs::Permissions::from_mode(0o700));
    }
    if let Some(parent) = conf.parent() {
        if !parent.as_os_str().is_empty() && !parent.exists() {
            fs::create_dir_all(parent)?;
            let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
        }
    }
    if !conf.exists() {
        match OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(conf)
        {
            Ok(mut file) => {
                file.write_all(WPA_DEFAULT_CONFIG.as_bytes())?;
                file.sync_all().ok();
            }
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {}
            Err(e) => return Err(e),
        }
    }
    Ok(())
}

/// Arguments for the supervised foreground supplicant process.
pub fn wpa_supplicant_args(iface: &str, conf: &Path, run_dir: &Path) -> Vec<String> {
    vec![
        "-i".to_string(),
        iface.to_string(),
        "-c".to_string(),
        conf.display().to_string(),
        "-C".to_string(),
        run_dir.display().to_string(),
    ]
}

/// Spawn a foreground wpa_supplicant for one wireless interface.
pub fn spawn_wpa_supplicant(
    binary: &Path,
    iface: &str,
    conf: &Path,
    run_dir: &Path,
) -> io::Result<Child> {
    let mut cmd = Command::new(binary);
    cmd.args(wpa_supplicant_args(iface, conf, run_dir));
    cmd.env("PATH", tool_path());
    cmd.stdin(Stdio::null());
    cmd.stdout(Stdio::null());
    cmd.stderr(Stdio::null());
    cmd.spawn()
}

/// Path of wpa_supplicant's per-interface control socket.
pub fn ctrl_path(run_dir: &Path, iface: &str) -> PathBuf {
    run_dir.join(iface)
}

/// Poll for the control socket to appear after starting the supplicant.
pub fn wait_for_ctrl(run_dir: &Path, iface: &str, timeout: Duration) -> bool {
    let path = ctrl_path(run_dir, iface);
    let deadline = Instant::now() + timeout;
    loop {
        if path.exists() {
            return true;
        }
        if Instant::now() >= deadline {
            return false;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

/// A bound client datagram socket talking to one wpa_supplicant interface.
pub struct WpaCtrl {
    sock: UnixDatagram,
    local_path: PathBuf,
    remote_path: PathBuf,
}

impl WpaCtrl {
    pub fn open(run_dir: &Path, iface: &str, timeout: Duration) -> io::Result<Self> {
        fs::create_dir_all(run_dir)?;
        let remote_path = ctrl_path(run_dir, iface);
        let seq = NEXT_CTRL.fetch_add(1, Ordering::Relaxed);
        let local_path = run_dir.join(format!("kelp-netd-{}-{:x}", std::process::id(), seq));
        let _ = fs::remove_file(&local_path);
        let sock = UnixDatagram::bind(&local_path)?;
        sock.set_read_timeout(Some(timeout))?;
        sock.set_write_timeout(Some(timeout))?;
        Ok(Self {
            sock,
            local_path,
            remote_path,
        })
    }

    pub fn request(&self, command: &str) -> Result<String, String> {
        self.sock
            .send_to(command.as_bytes(), &self.remote_path)
            .map_err(|e| format!("wpa_supplicant send failed: {e}"))?;
        let mut buf = vec![0u8; 128 * 1024];
        let n = self
            .sock
            .recv(&mut buf)
            .map_err(|e| format!("wpa_supplicant reply failed: {e}"))?;
        Ok(String::from_utf8_lossy(&buf[..n]).into_owned())
    }
}

impl Drop for WpaCtrl {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.local_path);
    }
}

fn first_line(response: &str) -> &str {
    response.lines().next().unwrap_or("").trim()
}

fn is_ok(response: &str) -> bool {
    first_line(response).starts_with("OK")
}

fn require_ok(response: &str, what: &str) -> Result<(), String> {
    if is_ok(response) {
        Ok(())
    } else {
        Err(format!("{what} failed: {}", first_line(response)))
    }
}

/// Quote a value for wpa_supplicant's `SET_NETWORK` string parser.
pub fn quote_wpa_value(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    out.push('"');
    for ch in value.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            other => out.push(other),
        }
    }
    out.push('"');
    out
}

/// Format a validated passphrase for `SET_NETWORK psk`: a raw 64-hex-digit
/// PSK must stay unquoted so wpa_supplicant decodes it as a key.
fn psk_value(psk: &str) -> String {
    if psk.len() == 64 && psk.bytes().all(|b| b.is_ascii_hexdigit()) {
        psk.to_string()
    } else {
        quote_wpa_value(psk)
    }
}

pub fn validate_psk(psk: &str) -> Result<(), String> {
    if psk.is_empty() {
        // Open network.
        return Ok(());
    }
    if psk
        .chars()
        .any(|c| c == '\n' || c == '\r' || c == '\t' || c == '\0')
    {
        return Err("passphrase contains an unsupported control character".into());
    }
    let bytes = psk.as_bytes();
    if bytes.len() == 64 && bytes.iter().all(|b| b.is_ascii_hexdigit()) {
        return Ok(());
    }
    if (8..=63).contains(&bytes.len()) {
        return Ok(());
    }
    Err("passphrase must be 8-63 characters or 64 hex digits".into())
}

pub fn validate_ssid(ssid: &str) -> Result<(), String> {
    if ssid.is_empty() {
        return Err("SSID must not be empty".into());
    }
    if ssid.as_bytes().len() > 32 {
        return Err("SSID must be at most 32 bytes".into());
    }
    if ssid
        .chars()
        .any(|c| c == '\n' || c == '\r' || c == '\t' || c == '\0')
    {
        return Err("SSID contains an unsupported control character".into());
    }
    Ok(())
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ScanEntry {
    pub ssid: String,
    pub bssid: String,
    pub frequency: String,
    pub signal: String,
    pub flags: String,
}

/// Parse the tab-separated `SCAN_RESULTS` reply from wpa_supplicant.
pub fn parse_scan_results(raw: &str) -> Vec<ScanEntry> {
    let mut entries = Vec::new();
    for line in raw.lines() {
        let line = line.trim_end_matches('\r');
        if line.trim().is_empty() {
            continue;
        }
        let mut fields = line.splitn(5, '\t');
        let (Some(bssid), Some(frequency), Some(signal), Some(flags), Some(ssid)) = (
            fields.next(),
            fields.next(),
            fields.next(),
            fields.next(),
            fields.next(),
        ) else {
            // Header line (`bssid / frequency / ...`) and malformed rows.
            continue;
        };
        // Reject the human header if a server used tabs in it.
        if bssid.eq_ignore_ascii_case("bssid") {
            continue;
        }
        entries.push(ScanEntry {
            ssid: sanitize_field(ssid),
            bssid: sanitize_field(bssid),
            frequency: sanitize_field(frequency),
            signal: sanitize_field(signal),
            flags: sanitize_field(flags),
        });
    }
    entries
}

fn sanitize_field(value: &str) -> String {
    value
        .chars()
        .map(|c| {
            if c == '\t' || c == '\n' || c == '\r' {
                ' '
            } else {
                c
            }
        })
        .collect()
}

pub fn format_scan_tsv(entries: &[ScanEntry]) -> String {
    let mut out = String::from("ssid\tbssid\tsignal\tfrequency\tflags\n");
    for entry in entries {
        out.push_str(&sanitize_field(&entry.ssid));
        out.push('\t');
        out.push_str(&sanitize_field(&entry.bssid));
        out.push('\t');
        out.push_str(&sanitize_field(&entry.signal));
        out.push('\t');
        out.push_str(&sanitize_field(&entry.frequency));
        out.push('\t');
        out.push_str(&sanitize_field(&entry.flags));
        out.push('\n');
    }
    out
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WpaStatus {
    pub wpa_state: Option<String>,
    pub ssid: Option<String>,
    pub id: Option<u32>,
}

pub fn parse_status(raw: &str) -> WpaStatus {
    let mut values = BTreeMap::new();
    for line in raw.lines() {
        if let Some((key, value)) = line.trim_end_matches('\r').split_once('=') {
            values.insert(key.trim().to_string(), value.to_string());
        }
    }
    WpaStatus {
        wpa_state: values.get("wpa_state").cloned(),
        ssid: values.get("ssid").cloned(),
        id: values.get("id").and_then(|v| v.trim().parse().ok()),
    }
}

pub fn query_status(ctrl: &WpaCtrl) -> Result<WpaStatus, String> {
    let raw = ctrl.request("STATUS")?;
    if first_line(&raw).starts_with("FAIL") {
        return Err(first_line(&raw).to_string());
    }
    Ok(parse_status(&raw))
}

/// Trigger a scan and wait for non-empty results (or an empty successful scan).
pub fn scan_wifi(ctrl: &WpaCtrl) -> Result<Vec<ScanEntry>, String> {
    let reply = ctrl.request("SCAN")?;
    let first = first_line(&reply);
    if first.starts_with("FAIL") && !first.starts_with("FAIL-BUSY") {
        return Err(format!("scan failed: {first}"));
    }
    let mut saw_success = false;
    for attempt in 0..25 {
        let reply = ctrl.request("SCAN_RESULTS")?;
        let first = first_line(&reply);
        if !first.starts_with("FAIL") {
            saw_success = true;
            let entries = parse_scan_results(&reply);
            if !entries.is_empty() {
                return Ok(entries);
            }
        }
        if attempt < 24 {
            std::thread::sleep(Duration::from_millis(200));
        }
    }
    if saw_success {
        Ok(Vec::new())
    } else {
        Err("scan results timed out".into())
    }
}

/// Add a network to wpa_supplicant, select it and persist the config.
pub fn connect_wifi(ctrl: &WpaCtrl, ssid: &str, psk: &str) -> Result<u32, String> {
    validate_ssid(ssid)?;
    validate_psk(psk)?;

    let reply = ctrl.request("ADD_NETWORK")?;
    let id: u32 = first_line(&reply)
        .parse()
        .map_err(|_| format!("ADD_NETWORK failed: {}", first_line(&reply)))?;
    let id_str = id.to_string();

    let result = (|| -> Result<(), String> {
        require_ok(
            &ctrl.request(&format!(
                "SET_NETWORK {id_str} ssid {}",
                quote_wpa_value(ssid)
            ))?,
            "SET_NETWORK ssid",
        )?;
        if psk.is_empty() {
            require_ok(
                &ctrl.request(&format!("SET_NETWORK {id_str} key_mgmt NONE"))?,
                "SET_NETWORK key_mgmt",
            )?;
        } else {
            require_ok(
                &ctrl.request(&format!("SET_NETWORK {id_str} psk {}", psk_value(psk)))?,
                "SET_NETWORK psk",
            )?;
            require_ok(
                &ctrl.request(&format!("SET_NETWORK {id_str} key_mgmt WPA-PSK SAE"))?,
                "SET_NETWORK key_mgmt",
            )?;
            require_ok(
                &ctrl.request(&format!("SET_NETWORK {id_str} ieee80211w 1"))?,
                "SET_NETWORK ieee80211w",
            )?;
        }
        require_ok(
            &ctrl.request(&format!("SET_NETWORK {id_str} scan_ssid 1"))?,
            "SET_NETWORK scan_ssid",
        )?;
        require_ok(
            &ctrl.request(&format!("SELECT_NETWORK {id_str}"))?,
            "SELECT_NETWORK",
        )?;
        require_ok(&ctrl.request("SAVE_CONFIG")?, "SAVE_CONFIG")?;
        Ok(())
    })();

    if let Err(err) = result {
        let _ = ctrl.request(&format!("REMOVE_NETWORK {id_str}"));
        return Err(err);
    }
    Ok(id)
}

pub fn disconnect_wifi(ctrl: &WpaCtrl) -> Result<(), String> {
    let reply = ctrl.request("DISCONNECT")?;
    let first = first_line(&reply);
    // wpa_supplicant returns FAIL when already disconnected; that is benign.
    if first.starts_with("OK") || first.starts_with("FAIL") {
        Ok(())
    } else {
        Err(format!("DISCONNECT failed: {first}"))
    }
}

pub fn forget_network(ctrl: &WpaCtrl, id: u32) -> Result<(), String> {
    require_ok(
        &ctrl.request(&format!("REMOVE_NETWORK {id}"))?,
        "REMOVE_NETWORK",
    )?;
    require_ok(&ctrl.request("SAVE_CONFIG")?, "SAVE_CONFIG")?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::AtomicU64;

    static TEST_NEXT: AtomicU64 = AtomicU64::new(0);

    fn temp_dir() -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "kelp-wpa-test-{}-{}",
            std::process::id(),
            TEST_NEXT.fetch_add(1, Ordering::SeqCst)
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn creates_default_config_and_preserves_existing() {
        let root = temp_dir();
        let run = root.join("run");
        let conf = root.join("etc/wpa_supplicant.conf");
        ensure_wpa_setup(&run, &conf).unwrap();
        assert!(run.is_dir());
        let text = fs::read_to_string(&conf).unwrap();
        assert!(text.contains("ctrl_interface=/run/wpa_supplicant"));
        assert!(text.contains("update_config=1"));
        let mode = fs::metadata(&conf).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);

        fs::write(&conf, "network={\n}\n").unwrap();
        ensure_wpa_setup(&run, &conf).unwrap();
        assert_eq!(fs::read_to_string(&conf).unwrap(), "network={\n}\n");
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn quotes_values_and_validates_credentials() {
        assert_eq!(quote_wpa_value("My Wi-Fi"), "\"My Wi-Fi\"");
        assert_eq!(quote_wpa_value("a\"b\\c"), "\"a\\\"b\\\\c\"");
        assert!(validate_ssid("Home").is_ok());
        assert!(validate_ssid("").is_err());
        assert!(validate_ssid("a\tb").is_err());
        assert!(validate_psk("").is_ok());
        assert!(validate_psk("short").is_err());
        assert!(validate_psk("12345678").is_ok());
        assert!(validate_psk(&"a".repeat(64)).is_ok());
        assert_eq!(psk_value(&"a".repeat(64)), "a".repeat(64));
        assert_eq!(psk_value("12345678"), "\"12345678\"");
        assert!(validate_psk(&"g".repeat(64)).is_err());
        assert!(validate_psk("1234567\n").is_err());
    }

    #[test]
    fn parses_and_formats_scan_results() {
        let raw = "bssid / frequency / signal level / flags / ssid\n\
                   aa:bb:cc:dd:ee:ff\t2412\t-42\t[WPA2-PSK-CCMP][ESS]\tCafe Wi-Fi\n\
                   ���\t5180\t-70\t[WPA2-PSK-CCMP][ESS]\tOther\n";
        let entries = parse_scan_results(raw);
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].ssid, "Cafe Wi-Fi");
        assert_eq!(entries[0].bssid, "aa:bb:cc:dd:ee:ff");
        assert_eq!(entries[0].signal, "-42");
        assert_eq!(entries[0].frequency, "2412");
        let tsv = format_scan_tsv(&entries);
        assert!(tsv.starts_with("ssid\tbssid\tsignal\tfrequency\tflags\n"));
        assert!(tsv.contains("Cafe Wi-Fi\taa:bb:cc:dd:ee:ff\t-42\t2412\t[WPA2-PSK-CCMP][ESS]\n"));
    }

    #[test]
    fn parses_status() {
        let status = parse_status("bssid=aa:bb\nssid=Home Net\nid=2\nwpa_state=COMPLETED\n");
        assert_eq!(status.wpa_state.as_deref(), Some("COMPLETED"));
        assert_eq!(status.ssid.as_deref(), Some("Home Net"));
        assert_eq!(status.id, Some(2));
    }

    struct FakeServer {
        handle: Option<std::thread::JoinHandle<Vec<String>>>,
    }

    impl FakeServer {
        fn start(path: PathBuf, respond: fn(&str) -> String, last_command: &'static str) -> Self {
            let sock = UnixDatagram::bind(&path).unwrap();
            sock.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            let handle = std::thread::spawn(move || {
                let mut seen = Vec::new();
                let mut buf = [0u8; 4096];
                loop {
                    let (n, addr) = sock.recv_from(&mut buf).unwrap();
                    let cmd = String::from_utf8_lossy(&buf[..n]).into_owned();
                    let response = respond(&cmd);
                    seen.push(cmd.clone());
                    sock.send_to_addr(response.as_bytes(), &addr).unwrap();
                    if cmd == last_command {
                        break;
                    }
                }
                seen
            });
            Self {
                handle: Some(handle),
            }
        }

        fn finish(mut self) -> Vec<String> {
            self.handle.take().unwrap().join().unwrap()
        }
    }

    #[test]
    fn connects_disconnects_and_forgets_through_control_socket() {
        let root = temp_dir();
        let run = root.join("run");
        fs::create_dir_all(&run).unwrap();
        let sock_path = ctrl_path(&run, "wlan0");

        let server = FakeServer::start(
            sock_path.clone(),
            |cmd| {
                if cmd == "ADD_NETWORK" {
                    "1\n".into()
                } else if cmd == "SCAN_RESULTS" {
                    "bssid / frequency / signal level / flags / ssid\n\
                     aa:bb:cc:dd:ee:ff\t2437\t-50\t[ESS]\tHome\n"
                        .into()
                } else {
                    "OK\n".into()
                }
            },
            "SAVE_CONFIG",
        );
        let ctrl = WpaCtrl::open(&run, "wlan0", Duration::from_secs(2)).unwrap();
        let id = connect_wifi(&ctrl, "Home Net", "correct horse").unwrap();
        assert_eq!(id, 1);
        let seen = server.finish();
        assert_eq!(seen[0], "ADD_NETWORK");
        assert!(seen.contains(&"SET_NETWORK 1 ssid \"Home Net\"".to_string()));
        assert!(seen.contains(&"SET_NETWORK 1 psk \"correct horse\"".to_string()));
        assert!(seen.contains(&"SELECT_NETWORK 1".to_string()));
        drop(ctrl);

        let _ = fs::remove_file(&sock_path);
        let server = FakeServer::start(sock_path.clone(), |_| "OK\n".into(), "SAVE_CONFIG");
        let ctrl = WpaCtrl::open(&run, "wlan0", Duration::from_secs(2)).unwrap();
        forget_network(&ctrl, 1).unwrap();
        let seen = server.finish();
        assert_eq!(seen, vec!["REMOVE_NETWORK 1", "SAVE_CONFIG"]);
        drop(ctrl);

        let _ = fs::remove_file(&sock_path);
        let server = FakeServer::start(sock_path.clone(), |_| "OK\n".into(), "DISCONNECT");
        let ctrl = WpaCtrl::open(&run, "wlan0", Duration::from_secs(2)).unwrap();
        disconnect_wifi(&ctrl).unwrap();
        assert_eq!(server.finish(), vec!["DISCONNECT"]);
        drop(ctrl);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn scans_via_control_socket() {
        let root = temp_dir();
        let run = root.join("run");
        fs::create_dir_all(&run).unwrap();
        let sock_path = ctrl_path(&run, "wlan0");
        let server = FakeServer::start(
            sock_path,
            |cmd| match cmd {
                "SCAN" => "OK\n".into(),
                "SCAN_RESULTS" => "bssid / frequency / signal level / flags / ssid\n\
                     aa:bb:cc:dd:ee:ff\t2412\t-42\t[ESS]\tCafe\n"
                    .into(),
                _ => "FAIL\n".into(),
            },
            "SCAN_RESULTS",
        );
        let ctrl = WpaCtrl::open(&run, "wlan0", Duration::from_secs(2)).unwrap();
        let entries = scan_wifi(&ctrl).unwrap();
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].ssid, "Cafe");
        let seen = server.finish();
        assert_eq!(seen, vec!["SCAN", "SCAN_RESULTS"]);
        drop(ctrl);
        fs::remove_dir_all(root).unwrap();
    }
}
