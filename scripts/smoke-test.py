#!/usr/bin/env python3
"""Boot the Kelp live ISO in QEMU and test it end to end over serial.

The initramfs carries the whole userland, so booting means the kernel runs
kelp-init (PID 1), which runs /etc/kelp/rc and starts the ttyS0
shell from /etc/kelp/services.toml. This script waits for boot, types
commands into that shell, and asserts on their output.

Usage: smoke-test.py ISO [LOG] [--uefi]
"""
import os
import re
import select
import subprocess
import sys
import time


def fail(msg, output):
    print(f"smoke test: FAILED: {msg}", file=sys.stderr)
    tail = bytes(output[-6000:]).decode(errors="replace") if not isinstance(output, str) else output[-6000:]
    sys.stderr.write("---- serial log (tail) ----\n" + tail + "\n---------------------------\n")
    return 1


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    iso = sys.argv[1]
    args = sys.argv[2:]
    uefi = "--uefi" in args
    args = [a for a in args if a != "--uefi"]
    log_path = args[0] if args else None
    mem = os.environ.get("SMOKE_MEM", "512M")
    timeout = float(os.environ.get("SMOKE_TIMEOUT", "240"))

    firmware = []
    if uefi:
        fw_variants = [
            ("/usr/share/OVMF/OVMF_CODE_4M.fd", "/usr/share/OVMF/OVMF_VARS_4M.fd"),
            ("/usr/share/OVMF/OVMF_CODE.fd", "/usr/share/OVMF/OVMF_VARS.fd"),
            ("/usr/share/edk2/x64/OVMF_CODE.4m.fd", "/usr/share/edk2/x64/OVMF_VARS.4m.fd"),
        ]
        for code, vars_src in fw_variants:
            if os.path.exists(code) and os.path.exists(vars_src):
                vars_file = os.path.join(
                    os.path.dirname(log_path) if log_path else "/tmp", "smoke-ovmf-vars.fd"
                )
                with open(vars_src, "rb") as src, open(vars_file, "wb") as dst:
                    dst.write(src.read())
                firmware = [
                    "-machine", "q35",
                    "-drive", f"if=pflash,format=raw,readonly=on,file={code}",
                    "-drive", f"if=pflash,format=raw,file={vars_file}",
                ]
                break
        if not firmware:
            for unified in ("/usr/share/ovmf/OVMF.fd", "/usr/share/OVMF/OVMF.fd"):
                if os.path.exists(unified):
                    firmware = ["-bios", unified]
                    break
        if not firmware:
            print("smoke test: no OVMF firmware found (install ovmf)", file=sys.stderr)
            return 2

    qemu = [
        "qemu-system-x86_64",
        "-m", mem,
        "-smp", "2",
        "-cpu", "max",
        *firmware,
        "-cdrom", iso,
        "-boot", "d",
        "-display", "none",
        "-serial", "stdio",
        "-monitor", "none",
        # User-mode networking with an emulated e1000 NIC exercises the
        # automatic DHCP service in the live image.
        "-nic", "user,model=e1000",
        "-no-reboot",
    ]
    print("smoke test: " + " ".join(qemu))
    proc = subprocess.Popen(
        qemu, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT
    )
    output = bytearray()

    def marker_seen(until):
        # The serial tty echoes typed commands, so require __MARKERS__ to be
        # complete output lines of their own.
        if not until.startswith(b"__"):
            return until in output
        return re.search(rb"(?m)^" + re.escape(until) + rb"\r?$",
                         bytes(output)) is not None

    def pump(until, deadline):
        """Read serial output until `until` appears or the deadline passes."""
        def done():
            return until is None or marker_seen(until)

        while time.time() < deadline:
            remaining = max(0.0, deadline - time.time())
            ready, _, _ = select.select([proc.stdout], [], [], min(0.2, remaining))
            if ready:
                chunk = os.read(proc.stdout.fileno(), 4096)
                if not chunk:
                    return done()
                output.extend(chunk)
                if done():
                    return True
            elif proc.poll() is not None:
                return done()
        return done()

    def send(text):
        proc.stdin.write(text.encode())
        proc.stdin.flush()

    boot_deadline = time.time() + timeout
    if not pump(b"kelp-init: boot complete", boot_deadline):
        proc.kill()
        return fail("system did not reach 'kelp-init: boot complete'", output)

    # Give getty a moment to hand the tty to /bin/sh, then run the checks in
    # the live shell. Lines echoed by the tty include the prompt, so the
    # markers are recognized as standalone output lines.
    # QEMU has no wireless adapters, so load both driver stacks explicitly
    # to verify the shipped firmware, modules and supplicant are present.
    wifi_cmds = (
        "modprobe iwlwifi 2>/dev/null || true\n"
        "modprobe iwlmvm 2>/dev/null || true\n"
        "modprobe iwlmld 2>/dev/null || true\n"
        "modprobe iwldvm 2>/dev/null || true\n"
        "modprobe rtw88_8822bu 2>/dev/null || true\n"
        "wpa_supplicant -v 2>&1 | head -n 1\n"
        "for m in cfg80211 mac80211 iwlwifi iwlmvm iwlmld iwldvm rtw88_core rtw88_usb rtw88_8822b rtw88_8822bu; do grep -q \"^$m \" /proc/modules && echo '__MOD_PRES''ENT__' \"$m\" || echo '__MOD_MISS''ING__' \"$m\"; done\n"
    )
    time.sleep(1.5)
    send(
        "\n"
        "echo __SMOKE_BEGIN__\n"
        "cat /etc/os-release\n"
        "uname -r\n"
        "dive --version\n"
        "kelp-install --version\n"
        "kelp-install-gui --version\n"
        "kelp-perf status\n"
        "kelp-zram status\n"
        "kelp-netd --version\n"
        "kelp-net --version\n"
        "for c in kelp-perf kelp-zram kelp-bench kelp-install-gui; do printf '%s: ' \"$c\"; command -v \"$c\" || echo MISSING; done\n"
        "test -x /etc/kelp/hw-probe.sh && echo __HW_PROBE_OK__\n"
        "i=0; while [ $i -lt 15 ] && [ ! -e /run/kelp-hw-probe.done ]; do sleep 1; i=$((i+1)); done; [ -e /run/kelp-hw-probe.done ] && echo __HW_PROBE_DONE__\n"
        "for c in flatpak firefox dmenu rofi; do command -v \"$c\" >/dev/null 2>&1 && echo '__OPT''IONAL_PRESENT__' \"$c\"; done\n"
        "for c in wpa_supplicant wpa_cli wpa_passphrase; do command -v \"$c\" >/dev/null 2>&1 || echo '__MISS''ING__' \"$c\"; done\n"
        "test -f /etc/wpa_supplicant/wpa_supplicant.conf.example && echo '__WPA_CONF_''EXAMPLE__'\n"
        "printf 'iwl-fw-count=%s\\n' \"$(ls /lib/firmware/iwlwifi-*.ucode /lib/firmware/iwlwifi-*.pnvm 2>/dev/null | wc -l)\"\n"
        "test -s /lib/firmware/rtw88/rtw8822b_fw.bin && echo '__RTW_FW__'\n"
        "dive list\n"
        "for p in linux-firmware-iwlwifi linux-firmware-rtw88 wpa_supplicant libnl; do dive list | grep -q \"^$p \" && echo '__WIFI_P''KG__' \"$p\" || echo '__WIFI_P''KG_MISSING__' \"$p\"; done\n"
        "cat /proc/swaps\n"
        "i=0; while [ $i -lt 30 ] && ! ip -4 addr show dev eth0 2>/dev/null | grep -q '10\\.0\\.2\\.15'; do sleep 1; i=$((i+1)); done\n"
        "ip -4 addr show dev eth0\n"
        "cat /etc/resolv.conf\n"
        "i=0; while [ $i -lt 20 ] && ! kelp-net status 2>/dev/null | grep -q 'bound'; do sleep 1; i=$((i+1)); done\n"
        "kelp-net status\n"
        "printf 'sched_bore='; cat /proc/sys/kernel/sched_bore\n"
        "printf 'thp='; cat /sys/kernel/mm/transparent_hugepage/enabled\n"
        "if [ -e /proc/sys/kernel/split_lock_mitigate ]; then printf 'split_lock_mitigate=%s\\n' \"$(cat /proc/sys/kernel/split_lock_mitigate)\"; else printf 'split_lock_mitigate=%s\\n' compiled-out; fi\n"
        "printf 'dev-perms='; stat -c '%a' /dev/tty0; \n"
        "printf 'dri-perms=%s\\n' \"$(stat -c %a /dev/dri/card0 2>/dev/null)\"\n"
        "i=0; while [ $i -lt 30 ] && [ \"$(stat -c %a /dev/input/event0 2>/dev/null)\" != 666 ]; do sleep 1; i=$((i+1)); done; [ -e /dev/input/event0 ] && printf 'input-perms=%s\\n' \"$(stat -c %a /dev/input/event0)\"\n"
        + wifi_cmds +
        "free -m\n"
        "echo __SMOKE_DONE__\n"
    )
    if not pump(b"__SMOKE_DONE__", time.time() + 60):
        proc.kill()
        return fail("shell checks did not finish (no __SMOKE_DONE__)", output)

    # Ask the live system to power off; -no-reboot makes QEMU exit.
    send("poweroff -f\n")
    end = time.time() + 20
    while time.time() < end and proc.poll() is None:
        pump(None, time.time() + 0.2)
    if proc.poll() is None:
        proc.kill()
    proc.wait()
    text = output.decode(errors="replace")
    if log_path:
        with open(log_path, "w") as f:
            f.write(text)

    # ---- assertions -----------------------------------------------------
    if "Initramfs unpacking failed" in text:
        return fail("initramfs unpacking failed (live rootfs is incomplete)", output)
    lines = [line.rstrip("\r") for line in text.splitlines()]
    try:
        begin = lines.index("__SMOKE_BEGIN__")
        done = lines.index("__SMOKE_DONE__", begin + 1)
    except ValueError:
        return fail("markers not found as standalone lines", output)
    session = "\n".join(lines[begin + 1 : done])

    checks = [
        ('NAME="Kelp Linux"', "os-release NAME"),
        ("ID=kelp", "os-release ID"),
        ("kelp-init: boot complete", "init boot complete"),
        ("-kelp", "kernel release suffix"),
        ("dive ", "dive --version"),
        ("kelp-install ", "kelp-install --version"),
        ("kelp-install-gui 0.4.0", "kelp-install-gui --version"),
        ("kelp-netd 0.4.0", "kelp-netd --version"),
        ("kelp-net 0.4.0", "kelp-net --version"),
        ("Kelp performance profile: performance", "performance boot profile"),
        ("swappiness      : 100", "performance swappiness"),
        ("Kelp zram swap", "kelp-zram status"),
        ("swap            : active", "zram status active"),
        ("/usr/bin/kelp-perf", "kelp-perf installed"),
        ("/usr/bin/kelp-zram", "kelp-zram installed"),
        ("/usr/bin/kelp-bench", "kelp-bench installed"),
        ("/usr/bin/kelp-install-gui", "kelp-install-gui installed"),
        ("__HW_PROBE_OK__", "hw-probe script installed"),
        ("__HW_PROBE_DONE__", "background hardware probe completed"),
        ("glibc", "glibc installed"),
        ("busybox", "busybox installed"),
        ("kelp-init", "kelp-init installed"),
        ("kelp-base", "kelp-base installed"),
        ("kelp-net", "kelp-net installed"),
        ("kernel", "kernel installed"),
        ("/dev/zram0", "zram swap active"),
        ("10.0.2.15", "DHCP lease on eth0"),
        ("nameserver 10.0.2.3", "DHCP DNS in resolv.conf"),
        ("wired", "kelp-net status classifies eth0 as wired"),
        ("bound", "kelp-net status reports DHCP bound"),
        ("sched_bore=1", "BORE scheduler active"),
        ("thp=[always]", "transparent hugepages always"),
        ("split_lock_mitigate=compiled-out", "split-lock/bus-lock detection compiled out"),
        ("dev-perms=666", "tty device permissions relaxed"),
        ("dri-perms=666", "DRM card permissions relaxed"),
        ("input-perms=666", "evdev node permissions relaxed"),
    ]
    for needle, label in checks:
        haystack = text if label == "init boot complete" else session
        if needle not in haystack:
            return fail(f"missing {label} ({needle!r}) in smoke output", output)
    for line in session.splitlines():
        if line.startswith("__OPTIONAL_PRESENT__"):
            return fail(f"optional package present in live image ({line})", output)

    # The image ships Intel Wi-Fi and the target Realtek RTL8822BU adapter.
    wifi_checks = [
        ("__WIFI_PKG__ linux-firmware-iwlwifi", "Intel Wi-Fi firmware package installed"),
        ("__WIFI_PKG__ linux-firmware-rtw88", "Realtek rtw88 firmware package installed"),
        ("__WIFI_PKG__ wpa_supplicant", "wpa_supplicant package installed"),
        ("__WIFI_PKG__ libnl", "libnl package installed"),
        ("wpa_supplicant v", "wpa_supplicant runnable"),
        ("__WPA_CONF_EXAMPLE__", "wpa_supplicant example config installed"),
        ("iwl-fw-count=51", "Intel Wi-Fi firmware set installed"),
        ("__RTW_FW__", "RTL8822BU firmware installed"),
        ("__MOD_PRESENT__ cfg80211", "cfg80211 module loads"),
        ("__MOD_PRESENT__ mac80211", "mac80211 module loads"),
        ("__MOD_PRESENT__ iwlwifi", "iwlwifi module loads"),
        ("__MOD_PRESENT__ iwlmvm", "iwlmvm module loads"),
        ("__MOD_PRESENT__ iwlmld", "iwlmld module loads"),
        ("__MOD_PRESENT__ iwldvm", "iwldvm module loads"),
        ("__MOD_PRESENT__ rtw88_core", "rtw88 core module loads"),
        ("__MOD_PRESENT__ rtw88_usb", "rtw88 USB module loads"),
        ("__MOD_PRESENT__ rtw88_8822b", "rtw88 8822B chipset module loads"),
        ("__MOD_PRESENT__ rtw88_8822bu", "rtw88 8822BU USB module loads"),
    ]
    for needle, label in wifi_checks:
        if needle not in session:
            return fail(f"missing {label} ({needle!r}) in smoke output", output)
    for line in session.splitlines():
        if line.startswith("__MOD_MISSING__"):
            return fail(f"Wi-Fi kernel module failed to load ({line})", output)
        if line.startswith("__MISSING__"):
            return fail(f"Wi-Fi tool missing from live image ({line})", output)
        if line.startswith("__WIFI_PKG_MISSING__"):
            return fail(f"Wi-Fi package missing from live image ({line})", output)

    # Report the memory picture for the record (512M machine, live tmpfs rootfs).
    for line in lines[begin + 1 : done]:
        if "Mem:" in line:
            print("smoke test: " + line.strip())

    elapsed = time.time() - (boot_deadline - timeout)
    print(f"smoke test: PASSED ({elapsed:.1f}s total)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
