//! Network interface discovery, classification and link state from sysfs.
//!
//! With no udev, `/sys/class/net` is the authoritative list of network
//! interfaces. The daemon reads it on every netlink event and fallback tick.

use std::fs;
use std::io;
use std::path::Path;

/// Interface classes in DHCP route-metric order (lower metric wins).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NicKind {
    Wired,
    UsbTethering,
    Wireless,
}

impl NicKind {
    /// Route metric used for default routes installed by this interface.
    pub const fn metric(self) -> u16 {
        match self {
            NicKind::Wired => 100,
            NicKind::UsbTethering => 200,
            NicKind::Wireless => 300,
        }
    }

    pub const fn name(self) -> &'static str {
        match self {
            NicKind::Wired => "wired",
            NicKind::UsbTethering => "usb-tethering",
            NicKind::Wireless => "wireless",
        }
    }
}

/// Linux `IFF_UP` from `/sys/class/net/<iface>/flags`.
pub const IFF_UP: u32 = 0x1;

const USB_DRIVERS: [&str; 4] = ["rndis_host", "cdc_ether", "cdc_ncm", "ipheth"];

/// List non-loopback interfaces in `/sys/class/net`, sorted by name.
pub fn list_interfaces(sys_net: &Path) -> io::Result<Vec<String>> {
    let mut names = Vec::new();
    for entry in fs::read_dir(sys_net)? {
        let entry = match entry {
            Ok(entry) => entry,
            Err(_) => continue,
        };
        let name = entry.file_name();
        let Some(name) = name.to_str() else {
            continue;
        };
        if name == "lo" {
            continue;
        }
        if !entry.path().is_dir() {
            continue;
        }
        names.push(name.to_string());
    }
    names.sort();
    Ok(names)
}

fn read_uevent(path: &Path) -> String {
    fs::read_to_string(path)
        .unwrap_or_default()
        .to_ascii_lowercase()
}

/// Classify an interface from its sysfs node.
///
/// Wireless wins over USB tethering so a USB Wi-Fi adapter is supervised by
/// wpa_supplicant instead of being treated as an Ethernet tether. Everything
/// else is wired Ethernet.
pub fn classify_interface(sys_net: &Path, ifname: &str) -> NicKind {
    let path = sys_net.join(ifname);
    if path.join("wireless").exists() || path.join("phy80211").exists() {
        return NicKind::Wireless;
    }

    let lower_name = ifname.to_ascii_lowercase();
    if lower_name.starts_with("usb") || lower_name.starts_with("rndis") {
        return NicKind::UsbTethering;
    }

    // USB gadget / tether drivers can expose arbitrary names (for example
    // `enp0s...` or `eth1`), so inspect both the netdev uevent and the parent
    // device uevent for the driver name.
    let mut uevent = read_uevent(&path.join("uevent"));
    uevent.push_str(&read_uevent(&path.join("device/uevent")));
    if let Ok(driver) = fs::read_link(path.join("device/driver")) {
        if let Some(name) = driver.file_name().and_then(|s| s.to_str()) {
            uevent.push('\n');
            uevent.push_str(&name.to_ascii_lowercase());
        }
    }
    if USB_DRIVERS.iter().any(|driver| uevent.contains(driver)) {
        return NicKind::UsbTethering;
    }

    NicKind::Wired
}

/// Read `/sys/class/net/<iface>/carrier` (`1` = link, `0` = no link).
/// Drivers may return EINVAL while an interface is down; that is `None`.
pub fn read_carrier(sys_net: &Path, ifname: &str) -> Option<bool> {
    let raw = fs::read_to_string(sys_net.join(ifname).join("carrier")).ok()?;
    match raw.trim() {
        "1" => Some(true),
        "0" => Some(false),
        _ => None,
    }
}

/// Read the textual `operstate` (`up`, `down`, `unknown`, ...).
pub fn read_operstate(sys_net: &Path, ifname: &str) -> Option<String> {
    let raw = fs::read_to_string(sys_net.join(ifname).join("operstate")).ok()?;
    let value = raw.trim();
    if value.is_empty() {
        None
    } else {
        Some(value.to_string())
    }
}

/// Read the interface flags word from `/sys/class/net/<iface>/flags`.
pub fn read_flags(sys_net: &Path, ifname: &str) -> Option<u32> {
    let raw = fs::read_to_string(sys_net.join(ifname).join("flags")).ok()?;
    let text = raw.trim();
    let hex = text.strip_prefix("0x").or_else(|| text.strip_prefix("0X"));
    match hex {
        Some(hex) => u32::from_str_radix(hex, 16).ok(),
        None => text.parse::<u32>().ok(),
    }
}

pub fn is_link_up(flags: u32) -> bool {
    flags & IFF_UP != 0
}

/// Whether DHCP should be active for this interface state.
///
/// USB tethering is special: its `operstate`/`carrier` often reads `unknown`
/// even while it is usable, so DHCP starts immediately after the interface is
/// brought up. Wired and wireless wait for `carrier == "1"`.
pub fn wants_dhcp(kind: NicKind, carrier: Option<bool>) -> bool {
    match kind {
        NicKind::UsbTethering => true,
        NicKind::Wired | NicKind::Wireless => carrier == Some(true),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    static NEXT: AtomicU64 = AtomicU64::new(0);

    fn temp_sys_net() -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "kelp-iface-test-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::SeqCst)
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn lists_sorted_non_loopback_interfaces() {
        let root = temp_sys_net();
        for name in ["wlan0", "lo", "eth0", "usb0"] {
            fs::create_dir_all(root.join(name)).unwrap();
        }
        let names = list_interfaces(&root).unwrap();
        assert_eq!(names, vec!["eth0", "usb0", "wlan0"]);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn classifies_wireless_usb_and_wired() {
        let root = temp_sys_net();
        fs::create_dir_all(root.join("wlan0/wireless")).unwrap();
        fs::create_dir_all(root.join("wlan1/phy80211")).unwrap();
        fs::create_dir_all(root.join("usb0")).unwrap();
        fs::create_dir_all(root.join("rndis1")).unwrap();
        fs::create_dir_all(root.join("eth1/device")).unwrap();
        fs::write(
            root.join("eth1/device/uevent"),
            "DRIVER=cdc_ncm\nPRODUCT=1/2/3\n",
        )
        .unwrap();
        fs::create_dir_all(root.join("eth2")).unwrap();
        fs::write(root.join("eth2/uevent"), "INTERFACE=eth2\n").unwrap();

        assert_eq!(classify_interface(&root, "wlan0"), NicKind::Wireless);
        assert_eq!(classify_interface(&root, "wlan1"), NicKind::Wireless);
        assert_eq!(classify_interface(&root, "usb0"), NicKind::UsbTethering);
        assert_eq!(classify_interface(&root, "rndis1"), NicKind::UsbTethering);
        assert_eq!(classify_interface(&root, "eth1"), NicKind::UsbTethering);
        assert_eq!(classify_interface(&root, "eth2"), NicKind::Wired);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn usb_wifi_is_classified_as_wireless() {
        let root = temp_sys_net();
        fs::create_dir_all(root.join("usb0/wireless")).unwrap();
        fs::create_dir_all(root.join("usb0/device")).unwrap();
        fs::write(root.join("usb0/device/uevent"), "DRIVER=rndis_host\n").unwrap();
        assert_eq!(classify_interface(&root, "usb0"), NicKind::Wireless);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn reads_carrier_operstate_and_flags() {
        let root = temp_sys_net();
        fs::create_dir_all(root.join("eth0")).unwrap();
        fs::write(root.join("eth0/carrier"), "1\n").unwrap();
        fs::write(root.join("eth0/operstate"), "up\n").unwrap();
        fs::write(root.join("eth0/flags"), "0x1003\n").unwrap();
        assert_eq!(read_carrier(&root, "eth0"), Some(true));
        assert_eq!(read_operstate(&root, "eth0").as_deref(), Some("up"));
        let flags = read_flags(&root, "eth0").unwrap();
        assert!(is_link_up(flags));

        fs::write(root.join("eth0/carrier"), "0\n").unwrap();
        fs::write(root.join("eth0/flags"), "0x1002\n").unwrap();
        assert_eq!(read_carrier(&root, "eth0"), Some(false));
        assert!(!is_link_up(read_flags(&root, "eth0").unwrap()));
        assert_eq!(read_carrier(&root, "missing"), None);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn metrics_and_dhcp_readiness() {
        assert_eq!(NicKind::Wired.metric(), 100);
        assert_eq!(NicKind::UsbTethering.metric(), 200);
        assert_eq!(NicKind::Wireless.metric(), 300);
        assert!(wants_dhcp(NicKind::Wired, Some(true)));
        assert!(!wants_dhcp(NicKind::Wired, Some(false)));
        assert!(!wants_dhcp(NicKind::Wireless, None));
        assert!(wants_dhcp(NicKind::UsbTethering, Some(false)));
        assert!(wants_dhcp(NicKind::UsbTethering, None));
    }
}
