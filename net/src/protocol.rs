//! Text protocol between `kelp-net` and `kelp-netd` over `/run/kelp-net.sock`.
//!
//! Requests are one tab-separated line ending in `\n`:
//!
//! ```text
//! STATUS
//! SCAN
//! CONNECT<TAB><ssid><TAB><psk>
//! DISCONNECT
//! FORGET<TAB><id>
//! ```
//!
//! Responses are UTF-8 text ending in `\n`. Errors start with `ERR `; status
//! and scan results are tab-separated tables with a header row.

use crate::wpa::ScanEntry;

pub const STATUS_HEADER: &str = "interface\ttype\tcarrier\tmetric\tdhcp\twpa\tssid";
pub const SCAN_HEADER: &str = "SSID\tBSSID\tSIGNAL\tFLAGS\tFREQUENCY";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Request {
    Status,
    Scan,
    Connect { ssid: String, psk: String },
    Disconnect,
    Forget { id: u32 },
}

/// A single row of the `STATUS` response.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StatusRow {
    pub interface: String,
    pub kind: String,
    pub carrier: String,
    pub metric: u16,
    pub dhcp: String,
    pub wpa: String,
    pub ssid: String,
}

/// Replace characters that would break the line/tab based protocol.
pub fn sanitize_field(value: &str) -> String {
    value
        .chars()
        .map(|c| match c {
            '\t' | '\n' | '\r' => ' ',
            '\0' => ' ',
            c => c,
        })
        .collect()
}

/// Parse one client request.
pub fn parse_request(input: &str) -> Result<Request, String> {
    let line = input.trim_end_matches(['\r', '\n']);
    if line.is_empty() {
        return Err("empty request".into());
    }
    if line.contains('\n') || line.contains('\r') || line.contains('\0') {
        return Err("request must be a single line".into());
    }

    let mut fields = line.split('\t');
    let command = fields.next().unwrap_or("");
    let rest: Vec<&str> = fields.collect();

    match command {
        "STATUS" => {
            if !rest.is_empty() {
                return Err("STATUS takes no arguments".into());
            }
            Ok(Request::Status)
        }
        "SCAN" => {
            if !rest.is_empty() {
                return Err("SCAN takes no arguments".into());
            }
            Ok(Request::Scan)
        }
        "DISCONNECT" => {
            if !rest.is_empty() {
                return Err("DISCONNECT takes no arguments".into());
            }
            Ok(Request::Disconnect)
        }
        "CONNECT" => {
            if rest.is_empty() || rest.len() > 2 {
                return Err("usage: CONNECT<TAB><ssid><TAB><psk>".into());
            }
            let ssid = rest[0];
            let psk = rest.get(1).copied().unwrap_or("");
            if ssid.is_empty() {
                return Err("ssid must not be empty".into());
            }
            if ssid.len() > 32 {
                return Err("ssid must be at most 32 bytes".into());
            }
            if psk.len() > 64 {
                return Err("passphrase must be at most 64 bytes".into());
            }
            Ok(Request::Connect {
                ssid: ssid.to_string(),
                psk: psk.to_string(),
            })
        }
        "FORGET" => {
            if rest.len() != 1 {
                return Err("usage: FORGET<TAB><id>".into());
            }
            let id = rest[0]
                .trim()
                .parse::<u32>()
                .map_err(|_| "network id must be a non-negative integer".to_string())?;
            Ok(Request::Forget { id })
        }
        _ => Err(format!("unknown command '{}'", sanitize_field(command))),
    }
}

/// Build a `STATUS` response table.
pub fn format_status(rows: &[StatusRow]) -> String {
    let mut out = String::new();
    out.push_str(STATUS_HEADER);
    out.push('\n');
    for row in rows {
        let ssid = if row.ssid.is_empty() {
            "-".to_string()
        } else {
            sanitize_field(&row.ssid)
        };
        out.push_str(&format!(
            "{}\t{}\t{}\t{}\t{}\t{}\t{}\n",
            sanitize_field(&row.interface),
            sanitize_field(&row.kind),
            sanitize_field(&row.carrier),
            row.metric,
            sanitize_field(&row.dhcp),
            sanitize_field(&row.wpa),
            ssid,
        ));
    }
    out
}

/// Build a `SCAN` response table.
pub fn format_scan(entries: &[ScanEntry]) -> String {
    let mut out = String::new();
    out.push_str(SCAN_HEADER);
    out.push('\n');
    for entry in entries {
        let ssid = if entry.ssid.is_empty() {
            "(hidden)".to_string()
        } else {
            sanitize_field(&entry.ssid)
        };
        out.push_str(&format!(
            "{}\t{}\t{}\t{}\t{}\n",
            ssid,
            sanitize_field(&entry.bssid),
            entry.signal,
            sanitize_field(&entry.flags),
            sanitize_field(&entry.frequency),
        ));
    }
    out
}

/// Format an error response line.
pub fn format_error(message: &str) -> String {
    format!("ERR {}\n", sanitize_field(message))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_every_request() {
        assert_eq!(parse_request("STATUS\n"), Ok(Request::Status));
        assert_eq!(parse_request("SCAN\r\n"), Ok(Request::Scan));
        assert_eq!(parse_request("DISCONNECT\n"), Ok(Request::Disconnect));
        assert_eq!(
            parse_request("CONNECT\tMy Wi-Fi\tsecret pass\n"),
            Ok(Request::Connect {
                ssid: "My Wi-Fi".into(),
                psk: "secret pass".into(),
            })
        );
        assert_eq!(
            parse_request("CONNECT\tOpen Net\t\n"),
            Ok(Request::Connect {
                ssid: "Open Net".into(),
                psk: String::new(),
            })
        );
        assert_eq!(
            parse_request("CONNECT\tOpen Net"),
            Ok(Request::Connect {
                ssid: "Open Net".into(),
                psk: String::new(),
            })
        );
        assert_eq!(parse_request("FORGET\t7\n"), Ok(Request::Forget { id: 7 }));
    }

    #[test]
    fn rejects_bad_requests() {
        assert!(parse_request("").is_err());
        assert!(parse_request("STATUS\tx").is_err());
        assert!(parse_request("CONNECT\t\tpass").is_err());
        assert!(parse_request("CONNECT\tssid\tpass\textra").is_err());
        assert!(parse_request("FORGET\tnot-a-number").is_err());
        assert!(parse_request("FORGET").is_err());
        assert!(parse_request("BOGUS").is_err());
        assert!(parse_request("STATUS\nSCAN").is_err());
        assert!(parse_request("CONNECT\t\t12345678").is_err());
    }

    #[test]
    fn formats_status_and_scan_tables() {
        let rows = vec![StatusRow {
            interface: "eth0".into(),
            kind: "wired".into(),
            carrier: "1".into(),
            metric: 100,
            dhcp: "bound".into(),
            wpa: "-".into(),
            ssid: "-".into(),
        }];
        let text = format_status(&rows);
        assert!(text.starts_with(&format!("{STATUS_HEADER}\n")));
        assert!(text.contains("eth0\twired\t1\t100\tbound\t-\t-\n"));

        let entries = vec![ScanEntry {
            ssid: "Cafe\nWiFi".into(),
            bssid: "aa:bb:cc:dd:ee:ff".into(),
            frequency: "2412".into(),
            signal: "-47".into(),
            flags: "[WPA2-PSK-CCMP][ESS]".into(),
        }];
        let scan = format_scan(&entries);
        assert!(scan.starts_with(&format!("{SCAN_HEADER}\n")));
        assert!(scan.contains("Cafe WiFi\taa:bb:cc:dd:ee:ff\t-47\t[WPA2-PSK-CCMP][ESS]\t2412\n"));
        assert_eq!(format_error("bad\nline"), "ERR bad line\n");
    }
}
