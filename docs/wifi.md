# Intel Wi-Fi

Intel Wi-Fi support is part of the single Kelp live ISO
(`kelp-<version>-x86_64.iso`) and of systems installed from it. The image
includes `linux-firmware-iwlwifi`, `wpa_supplicant` (which pulls in `libnl`)
and the modular `iwlwifi` kernel stack; there is no separate Wi-Fi image.

The modules (`iwlwifi`, `iwlmvm`, `iwlmld`, `iwldvm`, plus `cfg80211` and
`mac80211`) stay modular because installed systems have no initramfs and
need the root filesystem mounted before firmware can be read. They are small
and cost nothing when not loaded, so machines without Intel wireless
hardware skip the probe.

## Scope

`linux-firmware-iwlwifi` contains 51 verified blobs (about 52 MiB) pinned to
the `linux-firmware` `20261224` tag (commit
`943d364590d7e386d99efb75146b21bb4b91beaa`). Upstream stores them under
`intel/iwlwifi/`; the package installs them flat under `/lib/firmware/`
because that is where the Linux 6.18.71 driver looks.

Covered Intel families:

- **Legacy DVM** (with `iwldvm`): 5000/5150/6000/6050/6000g2,
  100/105/135/2000/2030, 7260/3160/7265/7265D/3168, 8000C/8265 and
  9000/9260.
- **Wi-Fi 6 / 6E** (with `iwlmvm`): 22000 (`Qu`/`QuZ`/`cc`) and the
  AX200/AX201/AX203/AX101 and AX210/AX211/AX411/AX231 `ty`/`so`/`ma`
  families.
- **Wi-Fi 7** (with `iwlmld`): BE200/BE201/BE202 (`bz` FM), BE401 (`gl`
  FM), BE211 (`sc` WH) and `sc` GF.

Desktop PCIe cards such as AX200, AX210 and BE200 are covered, as are the
Intel CNVi AX201/AX211 parts when the platform exposes them as a supported
PCI function (CNVi operation still depends on the chipset/BIOS).

Not included:

- non-Intel chipsets (Realtek, MediaTek, Atheros, Broadcom) and USB Wi-Fi
  adapters;
- 3945/4965 (`iwlegacy`, which Kelp does not enable);
- Wi-Fi 7 `sc2` files and `bz`/`sc` files that require core API 107+ (newer
  than Linux 6.18.71's `iwlwifi` core max of 99);
- `dr`/Wi-Fi 8 blobs, for which the pinned linux-firmware revision has no
  files supported by Linux 6.18.71.

The manifest is `packages/linux-firmware-iwlwifi/files.sha256`;
`packages/linux-firmware-iwlwifi/build.sh` fetches every file from the pinned
commit, verifies its SHA-256, and installs exactly the manifest set.

## Boot behaviour

On boot `/etc/kelp/rc` launches `/etc/kelp/hw-probe.sh` in the background.
For Wi-Fi it checks all of the following before doing anything:

1. an Intel PCI device (`vendor` `0x8086`) with wireless class `0x028*`;
2. at least one `/lib/firmware/iwlwifi-*.ucode` blob from
   `linux-firmware-iwlwifi`;
3. `modprobe` is available.

Only then does it load `iwlwifi`, `iwlmvm`, `iwlmld` and `iwldvm`
(best-effort). The firmware blobs ship in the live image and installed copy;
the firmware guard only skips probing if the package was removed. Machines
without Intel Wi-Fi skip the probe entirely and log no firmware errors.

Once a wireless interface appears, `kelp-netd` (started by `services.toml`)
brings it up, supervises `wpa_supplicant` with `-C /run/wpa_supplicant` and
runs DHCP on it with a wireless route metric of 300. When no saved network
is configured it only supervises scanning; connecting uses the `kelp-net`
CLI over `/run/kelp-net.sock`:

```sh
kelp-net wifi scan
kelp-net wifi connect "My Wi-Fi" "my passphrase"
kelp-net status
kelp-net wifi disconnect
kelp-net wifi forget "My Wi-Fi"
```

`kelp-net` writes the network block to
`/etc/wpa_supplicant/wpa_supplicant.conf` (mode 0600) and waits for
association and the DHCP lease. WPA3-Personal (SAE) networks are supported
by setting `key_mgmt=SAE` in the saved block.

## Manual setup

Manual setup also works. Identify the interface (`ip link`; it is usually
`wlan0`), create a configuration file, and start the supplicant and DHCP
client manually:

```sh
ip link
cp /etc/wpa_supplicant/wpa_supplicant.conf.example /etc/wpa_supplicant/wpa_supplicant.conf
wpa_passphrase "My Wi-Fi" "my passphrase" >> /etc/wpa_supplicant/wpa_supplicant.conf
chmod 600 /etc/wpa_supplicant/wpa_supplicant.conf
wpa_supplicant -B -i wlan0 -c /etc/wpa_supplicant/wpa_supplicant.conf
udhcpc -i wlan0
```

Check association with `wpa_cli status` and the lease with `ip -4 addr show
dev wlan0`. For WPA3-Personal (SAE), write the network block directly with
`key_mgmt=SAE` and `ieee80211w=2` instead of using `wpa_passphrase` (which
generates WPA-PSK entries by default). The example file lives at
`/etc/wpa_supplicant/wpa_supplicant.conf.example`.

An older installed system whose live root predates the bundled Wi-Fi
packages can add them from the binary repository:

```sh
dive add linux-firmware-iwlwifi wpa_supplicant
```

The kernel package already contains the modules; reboot (or run the four
`modprobe` commands as root) after installing the firmware.
