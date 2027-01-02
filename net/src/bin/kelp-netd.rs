//! `kelp-netd` — network manager daemon for Kelp Linux.

use std::env;

use kelp_net::{daemon, VERSION};

const USAGE: &str = "\
Usage: kelp-netd [options]

Options:
  -h, --help       Show this help
  -V, --version    Show version

With no options, supervise DHCP on wired/USB-tethering/wireless interfaces
and (when installed) wpa_supplicant, serving /run/kelp-net.sock.";

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    match args
        .iter()
        .map(String::as_str)
        .collect::<Vec<_>>()
        .as_slice()
    {
        ["-h"] | ["--help"] => {
            println!("{USAGE}");
        }
        ["-V"] | ["--version"] => {
            println!("kelp-netd {VERSION}");
        }
        [] => {
            std::process::exit(daemon::run());
        }
        other => {
            eprintln!("kelp-netd: unknown argument '{}'", other[0]);
            eprintln!("{USAGE}");
            std::process::exit(2);
        }
    }
}
