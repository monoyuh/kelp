# Wi-Fi

The live ISO includes Intel Wi-Fi firmware and support for the TP-Link Archer
T3U Plus USB adapter using Realtek RTL8822BU: the in-kernel `rtw88_8822bu`
driver, its required firmware, `wpa_supplicant` and `libnl`. The same
packages and kernel modules are copied to installed systems.

`linux-firmware-rtw88` contains `/lib/firmware/rtw88/rtw8822b_fw.bin`,
pinned to commit
`9a2a3333228a853a6e1f0fbb4ce0176335c337df` of
`external-mirrors/linux-firmware` and verified against
`packages/linux-firmware-rtw88/files.sha256`. The driver is part of the Linux
6.18 kernel; no out-of-tree DKMS module is needed.

Intel PCIe and CNVi adapters using `iwlwifi` are also supported by the
bundled `linux-firmware-iwlwifi` package, which contains 51 verified firmware
files for Intel adapters ranging from legacy DVM through Wi-Fi 7.

## Boot and networking

On boot `/etc/kelp/rc` launches `/etc/kelp/hw-probe.sh` in the background.
When RTL8822BU firmware is present, the probe loads `rtw88_8822bu`;
the module pulls in the rtw88 core, USB transport, chipset and mac80211
dependencies. For Intel PCIe Wi-Fi, it loads the iwlwifi stack when matching
hardware and firmware are present. `kelp-netd` detects either wireless interface,
supervises `wpa_supplicant` and runs DHCP after association.

Use the `kelp-net` CLI to scan and manage networks:

```sh
kelp-net wifi scan
kelp-net wifi connect "My Wi-Fi" "my passphrase"
kelp-net status
kelp-net wifi disconnect
kelp-net wifi forget "My Wi-Fi"
```

WPA3-Personal (SAE) is supported by setting `key_mgmt=SAE` in the saved
network block.

## Manual setup

If configuring the connection manually, identify the wireless interface
with `ip link` (often `wlan0`) and start the supplicant and DHCP client:

```sh
cp /etc/wpa_supplicant/wpa_supplicant.conf.example /etc/wpa_supplicant/wpa_supplicant.conf
wpa_passphrase "My Wi-Fi" "my passphrase" >> /etc/wpa_supplicant/wpa_supplicant.conf
chmod 600 /etc/wpa_supplicant/wpa_supplicant.conf
wpa_supplicant -B -i wlan0 -c /etc/wpa_supplicant/wpa_supplicant.conf
udhcpc -i wlan0
```

Check association with `wpa_cli status` and the lease with
`ip -4 addr show dev wlan0`.

## Other adapters

This live-image profile includes Intel `iwlwifi` and Realtek RTL8822BU.
Other Realtek, MediaTek, Atheros and Broadcom adapters are not guaranteed.
