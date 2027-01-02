//! kelp-netd / kelp-net — the zero-dependency network manager for Kelp Linux.
//!
//! The crate uses only `std`: raw Linux `AF_NETLINK`/`RTMGRP_LINK` FFI for
//! link hotplug events, sysfs for interface classification, BusyBox `ip` and
//! `udhcpc` for link/DHCP management, and Unix domain sockets for both the
//! `wpa_supplicant` control interface and the local `kelp-net` CLI protocol.

pub mod cli;
pub mod daemon;
pub mod dhcp;
pub mod iface;
pub mod netlink;
pub mod protocol;
pub mod wpa;

#[cfg(test)]
pub mod testutil;

pub const VERSION: &str = env!("CARGO_PKG_VERSION");

/// Path of the daemon control socket used by `kelp-net`.
pub const CONTROL_SOCKET: &str = "/run/kelp-net.sock";
/// BusyBox udhcpc hook that installs addresses, routes and DNS.
pub const UDHCPC_SCRIPT: &str = "/etc/kelp/udhcpc.script";
/// Directory holding wpa_supplicant per-interface control sockets.
pub const WPA_RUN_DIR: &str = "/run/wpa_supplicant";
/// Persistent wpa_supplicant configuration (created on demand, mode 0600).
pub const WPA_CONF: &str = "/etc/wpa_supplicant/wpa_supplicant.conf";
/// sysfs directory listing network interfaces.
pub const SYS_CLASS_NET: &str = "/sys/class/net";
