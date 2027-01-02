//! `kelp-net` command-line client for `kelp-netd`.
//!
//! Commands are translated into the small text protocol served on
//! `/run/kelp-net.sock` and the raw TSV response is printed.

use std::env;
use std::io::{self, Read, Write};
use std::net::Shutdown;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::Duration;

use crate::{CONTROL_SOCKET, VERSION};

pub const USAGE: &str = "\
Usage: kelp-net <command> [arguments]

Commands:
  status                         Show interfaces, DHCP and Wi-Fi state
  wifi scan                      Scan for wireless networks
  wifi connect <ssid> [pass]     Join a wireless network (pass omitted = open)
  wifi disconnect                Disconnect the current wireless network
  wifi forget <id>               Remove a saved wireless network by id

Options:
  -h, --help                     Show this help
  -V, --version                  Show version";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Action {
    Help,
    Version,
    Request(String),
}

fn validate_ssid(ssid: &str) -> Result<(), String> {
    if ssid.is_empty() {
        return Err("SSID must not be empty".into());
    }
    if ssid.len() > 32 {
        return Err("SSID must be at most 32 bytes".into());
    }
    if ssid
        .bytes()
        .any(|b| b == b'\t' || b == b'\n' || b == b'\r' || b == 0)
    {
        return Err("SSID contains an unsupported control character".into());
    }
    Ok(())
}

fn validate_psk(psk: &str) -> Result<(), String> {
    if psk.len() > 64 {
        return Err("passphrase must be at most 64 bytes".into());
    }
    if psk
        .bytes()
        .any(|b| b == b'\t' || b == b'\n' || b == b'\r' || b == 0)
    {
        return Err("passphrase contains an unsupported control character".into());
    }
    Ok(())
}

/// Parse arguments (without argv[0]) into a CLI action or a user-facing error.
pub fn parse_args(args: &[String]) -> Result<Action, String> {
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    match words.as_slice() {
        ["-h"] | ["--help"] => Ok(Action::Help),
        ["-V"] | ["--version"] => Ok(Action::Version),
        ["status"] => Ok(Action::Request("STATUS\n".into())),
        ["wifi", "scan"] => Ok(Action::Request("SCAN\n".into())),
        ["wifi", "disconnect"] => Ok(Action::Request("DISCONNECT\n".into())),
        ["wifi", "connect", ssid] => {
            validate_ssid(ssid)?;
            Ok(Action::Request(format!("CONNECT\t{ssid}\t\n")))
        }
        ["wifi", "connect", ssid, psk] => {
            validate_ssid(ssid)?;
            validate_psk(psk)?;
            Ok(Action::Request(format!("CONNECT\t{ssid}\t{psk}\n")))
        }
        ["wifi", "forget", id] => {
            let id = id.parse::<u32>().map_err(|_| {
                format!("invalid network id '{id}' (expected a non-negative integer)")
            })?;
            Ok(Action::Request(format!("FORGET\t{id}\n")))
        }
        [] => Err("missing command".into()),
        [other, ..] => Err(format!("unknown command '{other}'")),
    }
}

fn default_socket() -> PathBuf {
    env::var_os("KELP_NET_SOCKET")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(CONTROL_SOCKET))
}

/// Run the CLI with explicit arguments and daemon socket path.
pub fn run_with_socket(args: &[String], socket: &Path) -> i32 {
    match parse_args(args) {
        Ok(Action::Help) => {
            println!("{USAGE}");
            0
        }
        Ok(Action::Version) => {
            println!("kelp-net {VERSION}");
            0
        }
        Ok(Action::Request(request)) => send_request(socket, &request),
        Err(err) => {
            eprintln!("kelp-net: {err}");
            eprintln!("{USAGE}");
            2
        }
    }
}

fn send_request(socket: &Path, request: &str) -> i32 {
    let mut stream = match UnixStream::connect(socket) {
        Ok(stream) => stream,
        Err(err) => {
            eprintln!(
                "kelp-net: cannot connect to {}: {err} (is kelp-netd running?)",
                socket.display()
            );
            return 1;
        }
    };
    let _ = stream.set_read_timeout(Some(Duration::from_secs(20)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));
    if let Err(err) = stream.write_all(request.as_bytes()) {
        eprintln!("kelp-net: send failed: {err}");
        return 1;
    }
    let _ = stream.shutdown(Shutdown::Write);
    let mut response = String::new();
    if let Err(err) = stream.read_to_string(&mut response) {
        eprintln!("kelp-net: receive failed: {err}");
        return 1;
    }
    if response.is_empty() {
        eprintln!("kelp-net: daemon closed the connection without a response");
        return 1;
    }
    if let Some(rest) = response.strip_prefix("ERR ") {
        eprintln!("kelp-net: {}", rest.trim_end_matches(['\r', '\n']));
        return 1;
    }
    let mut out = io::stdout().lock();
    let _ = out.write_all(response.as_bytes());
    if !response.ends_with('\n') {
        let _ = out.write_all(b"\n");
    }
    let _ = out.flush();
    0
}

/// Entry point used by the `kelp-net` binary.
pub fn main() -> i32 {
    let args: Vec<String> = env::args().skip(1).collect();
    run_with_socket(&args, &default_socket())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testutil::TempDir;
    use std::os::unix::net::UnixListener;
    use std::thread;

    fn s(items: &[&str]) -> Vec<String> {
        items.iter().map(|v| v.to_string()).collect()
    }

    #[test]
    fn parses_all_commands() {
        assert_eq!(parse_args(&s(&["--help"])), Ok(Action::Help));
        assert_eq!(parse_args(&s(&["-V"])), Ok(Action::Version));
        assert_eq!(
            parse_args(&s(&["status"])),
            Ok(Action::Request("STATUS\n".into()))
        );
        assert_eq!(
            parse_args(&s(&["wifi", "scan"])),
            Ok(Action::Request("SCAN\n".into()))
        );
        assert_eq!(
            parse_args(&s(&["wifi", "disconnect"])),
            Ok(Action::Request("DISCONNECT\n".into()))
        );
        assert_eq!(
            parse_args(&s(&["wifi", "connect", "Cafe WiFi"])),
            Ok(Action::Request("CONNECT\tCafe WiFi\t\n".into()))
        );
        assert_eq!(
            parse_args(&s(&["wifi", "connect", "Cafe WiFi", "secret pass"])),
            Ok(Action::Request("CONNECT\tCafe WiFi\tsecret pass\n".into()))
        );
        assert_eq!(
            parse_args(&s(&["wifi", "forget", "3"])),
            Ok(Action::Request("FORGET\t3\n".into()))
        );
    }

    #[test]
    fn rejects_bad_arguments() {
        assert!(parse_args(&[]).is_err());
        assert!(parse_args(&s(&["bogus"])).is_err());
        assert!(parse_args(&s(&["wifi"])).is_err());
        assert!(parse_args(&s(&["wifi", "connect"])).is_err());
        assert!(parse_args(&s(&["wifi", "connect", ""])).is_err());
        assert!(parse_args(&s(&["wifi", "connect", "a\tb"])).is_err());
        assert!(parse_args(&s(&["wifi", "connect", "ssid", "bad\tpass"])).is_err());
        assert!(parse_args(&s(&["wifi", "connect", "ssid", "pass", "extra"])).is_err());
        assert!(parse_args(&s(&["wifi", "forget", "-1"])).is_err());
        assert!(parse_args(&s(&["wifi", "forget", "abc"])).is_err());
        assert!(parse_args(&s(&["wifi", "forget"])).is_err());
    }

    #[test]
    fn sends_request_and_prints_response() {
        let tmp = TempDir::new("cli");
        let path = tmp.path().join("control.sock");
        let listener = UnixListener::bind(&path).unwrap();
        let handle = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut request = String::new();
            stream.read_to_string(&mut request).unwrap();
            assert_eq!(request, "STATUS\n");
            stream.write_all(b"interface\ttype\neth0\twired\n").unwrap();
        });
        let args = s(&["status"]);
        assert_eq!(run_with_socket(&args, &path), 0);
        handle.join().unwrap();
    }

    #[test]
    fn returns_nonzero_on_daemon_error() {
        let tmp = TempDir::new("cli-err");
        let path = tmp.path().join("control.sock");
        let listener = UnixListener::bind(&path).unwrap();
        let handle = thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let mut request = String::new();
            stream.read_to_string(&mut request).unwrap();
            stream.write_all(b"ERR scan failed\n").unwrap();
        });
        let args = s(&["wifi", "scan"]);
        assert_eq!(run_with_socket(&args, &path), 1);
        handle.join().unwrap();
    }

    #[test]
    fn returns_nonzero_when_daemon_is_absent() {
        let tmp = TempDir::new("cli-absent");
        let args = s(&["status"]);
        assert_eq!(run_with_socket(&args, &tmp.path().join("missing.sock")), 1);
    }
}
