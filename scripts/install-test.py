#!/usr/bin/env python3
"""End-to-end install test: boot the live ISO, install to a disk, reboot.

Runs QEMU with a throwaway sparse disk image, installs Kelp Linux from the
live ISO with a root password and a normal user, then boots the installed
system and logs in over the serial console. Works with KVM when available and
falls back to TCG.

Usage: install-test.py ISO WORKDIR [bios|uefi] [LOG]
"""
import os
import re
import select
import shutil
import subprocess
import sys
import time

OVMF_CODE_CANDIDATES = [
    "/usr/share/OVMF/OVMF_CODE_4M.fd",
    "/usr/share/OVMF/OVMF_CODE.fd",
    "/usr/share/edk2/x64/OVMF_CODE.4m.fd",
]
OVMF_VARS_CANDIDATES = [
    "/usr/share/OVMF/OVMF_VARS_4M.fd",
    "/usr/share/OVMF/OVMF_VARS.fd",
    "/usr/share/edk2/x64/OVMF_VARS.4m.fd",
]


def save_log(path, output):
    if path:
        with open(path, "wb") as f:
            f.write(bytes(output))


def fail(msg, output, log_path):
    save_log(log_path, output)
    print(f"install-test: FAILED: {msg}", file=sys.stderr)
    tail = (
        output[-10000:]
        if isinstance(output, str)
        else bytes(output[-10000:]).decode(errors="replace")
    )
    sys.stderr.write("---- serial log (tail) ----\n" + tail + "\n---------------------------\n")
    return 1


def find_ovmf():
    for code, vars_src in zip(OVMF_CODE_CANDIDATES, OVMF_VARS_CANDIDATES):
        if os.path.exists(code) and os.path.exists(vars_src):
            return code, vars_src
    return None


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    iso = os.path.abspath(sys.argv[1])
    work = os.path.abspath(sys.argv[2])
    mode = sys.argv[3] if len(sys.argv) > 3 else "bios"
    log_path = os.path.abspath(sys.argv[4]) if len(sys.argv) > 4 else None
    relaxed = os.environ.get("INSTALL_TEST_RELAXED") == "1"
    if mode not in ("bios", "uefi"):
        print("install-test: mode must be bios or uefi", file=sys.stderr)
        return 2

    os.makedirs(work, exist_ok=True)
    disk = os.path.join(work, f"disk-{mode}.img")
    vars_file = os.path.join(work, f"ovmf-vars-{mode}.fd")
    if os.path.exists(disk):
        os.unlink(disk)
    subprocess.run(["truncate", "-s", "4G", disk], check=True)

    kvm = (
        os.access("/dev/kvm", os.R_OK | os.W_OK)
        and os.environ.get("INSTALL_TEST_ACCEL") != "tcg"
    )
    accel = ["-accel", "kvm", "-cpu", "host"] if kvm else ["-accel", "tcg", "-cpu", "max"]

    firmware = []
    if mode == "uefi":
        ovmf = find_ovmf()
        if not ovmf:
            print("install-test: no OVMF firmware found (install ovmf)", file=sys.stderr)
            return 2
        code, vars_src = ovmf
        shutil.copyfile(vars_src, vars_file)
        firmware = [
            "-machine", "q35",
            "-drive", f"if=pflash,format=raw,readonly=on,file={code}",
            "-drive", f"if=pflash,format=raw,file={vars_file}",
        ]

    def run_vm(extra, script, boot_timeout, done_timeout, login=None):
        cmd = [
            "qemu-system-x86_64", "-m", "1024", "-smp", "2", *accel, *firmware,
            *extra,
            "-display", "none", "-serial", "stdio", "-monitor", "none",
            "-nic", "none", "-no-reboot",
        ]
        print("install-test: qemu " + mode + " (" + ("kvm" if kvm else "tcg") + ") ...")
        proc = subprocess.Popen(
            cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT
        )
        output = bytearray()

        def reached(until):
            if until.startswith(b"__"):
                # Shell input is echoed by the serial tty; require __MARKERS__
                # to be complete output lines so the echoed command cannot
                # satisfy the wait before it has run.
                return re.search(rb"(?m)^" + re.escape(until) + rb"\r?$",
                                 bytes(output)) is not None
            return until in output

        def pump(until, timeout):
            if until is not None and reached(until):
                return True
            deadline = time.time() + timeout
            while time.time() < deadline:
                ready, _, _ = select.select([proc.stdout], [], [], 0.2)
                if ready:
                    chunk = os.read(proc.stdout.fileno(), 4096)
                    if not chunk:
                        break
                    output.extend(chunk)
                    if until is not None and reached(until):
                        return True
                elif proc.poll() is not None:
                    break
            return until is not None and reached(until)

        def send(text):
            proc.stdin.write(text.encode())
            proc.stdin.flush()

        if not pump(b"kelp-init: boot complete", boot_timeout):
            proc.kill()
            return False, output, "boot did not complete"
        time.sleep(1.5)
        if login:
            user, password = login
            deadline = time.time() + 30
            # getty may already have printed the login prompt; send the name.
            if not pump(b"login:", 30):
                proc.kill()
                return False, output, "login prompt did not appear"
            time.sleep(0.2)
            send(user + "\n")
            if not pump(b"Password:", 20):
                proc.kill()
                return False, output, "password prompt did not appear"
            time.sleep(0.2)
            send(password + "\n")
            if not pump(b"root@kelp-test", 20):
                # Fallback prompt check for a differently configured test.
                if time.time() > deadline:
                    proc.kill()
                    return False, output, "login did not succeed"
            time.sleep(0.2)
        send(script)
        if not pump(b"__TEST_DONE__", done_timeout):
            proc.kill()
            return False, output, "script did not finish"
        send("poweroff -f\n")
        end = time.time() + 20
        while time.time() < end and proc.poll() is None:
            pump(None, 0.2)
        if proc.poll() is None:
            proc.kill()
        proc.wait()
        return True, output, ""

    # 1. Boot the live ISO and install to /dev/vda.
    install_extra = [
        "-cdrom", iso, "-boot", "d",
        "-drive", f"file={disk},if=virtio,format=raw",
    ]
    install_script = (
        "\n"
        "echo __TEST_BEGIN__\n"
        "kelp-install --yes --hostname kelp-test "
        "--root-password testroot --user tester --user-password testuser /dev/vda\n"
        "echo __INSTALL_RC=$?__\n"
        "echo __TEST_DONE__\n"
    )
    ok, out, err = run_vm(install_extra, install_script, 240, 600)
    if not ok:
        return fail(f"live install: {err}", out, log_path)
    text = out.decode(errors="replace")
    lines = [line.rstrip("\r") for line in text.splitlines()]
    if "__INSTALL_RC=0__" not in lines \
            or "Installed Kelp Linux to /dev/vda" not in text:
        return fail("installer reported failure", out, log_path)
    print("install-test: install completed")

    # 2. Boot the installed system from the disk and log in as root.
    if mode == "uefi":
        boot_extra = [
            "-drive", f"file={disk},if=virtio,format=raw", "-boot", "order=c",
        ]
    else:
        boot_extra = [
            "-drive", f"file={disk},if=virtio,format=raw", "-boot", "c",
        ]
    check_script = (
        "\n"
        "echo __TEST_BEGIN__\n"
        "cat /etc/hostname\n"
        "cat /etc/fstab\n"
        "cat /proc/cmdline\n"
        "uname -r\n"
        "id -u\n"
        "cat /etc/shadow | cut -d: -f1,2 | cut -c1-26\n"
        "ls -l /etc/shadow\n"
        "grep '^tester:' /etc/passwd\n"
        "grep '^tester:' /etc/group\n"
        "grep '^tester:' /etc/shadow | cut -d: -f1,2 | cut -c1-24\n"
        "ls -ld /home/tester\n"
        "su tester -c 'id -u'\n"
        "su tester -c 'HOME=/home/tester; export HOME; test -x \"$HOME/.icewm/startup\" && test -f \"$HOME/.config/underterm/config\" && stat -c \"%u:%g %a %n\" \"$HOME/.icewm/startup\" \"$HOME/.config/underterm/config\" && echo __SKEL_OK__'\n"
        "su tester -c 'HOME=/home/tester; export HOME; test -f \"$HOME/.icewm/theme\" && test -f \"$HOME/.icewm/keys\" && test -f \"$HOME/.icewm/preferences\" && test -f \"$HOME/.icewm/menu\" && grep -q KelpAurora \"$HOME/.icewm/theme\" && echo __RICE_OK__'\n"
        "cat /proc/swaps\n"
        "ls /boot\n"
        "[ -f /boot/limine.conf ] && echo __BOOT_MOUNTED__\n"
        "dive list\n"
        "kelp-install --version\n"
        "kelp-install-gui --version\n"
        "kelp-perf status\n"
        "kelp-zram status\n"
        "printf 'swappiness='; cat /proc/sys/vm/swappiness\n"
        "printf 'thp='; cat /sys/kernel/mm/transparent_hugepage/enabled\n"
        "if [ -e /proc/sys/kernel/split_lock_mitigate ]; then printf 'split_lock_mitigate=%s\\n' \"$(cat /proc/sys/kernel/split_lock_mitigate)\"; else printf 'split_lock_mitigate=%s\\n' compiled-out; fi\n"
        "test -x /usr/bin/kelp-perf && test -x /usr/bin/kelp-zram && test -x /usr/bin/kelp-bench && test -x /usr/bin/kelp-install-gui && echo __TOOLS_OK__\n"
        "test -s /usr/share/icewm/themes/KelpAurora/default.theme && test -s /root/.icewm/theme && test -s /root/.icewm/keys && echo __ROOT_RICE_OK__\n"
        "dive list > /tmp/dive-list.txt\n"
        "for p in flatpak firefox dmenu rofi xorgproto xcb-proto xtrans; do grep -q \"^$p \" /tmp/dive-list.txt && echo '__BAD_''PACKAGE__' \"$p\"; done\n"
        "for c in flatpak firefox dmenu rofi; do command -v \"$c\" >/dev/null 2>&1 && echo '__OPT''IONAL_PRESENT__' \"$c\"; done\n"
        "ls /lib/firmware/amdgpu/polaris10_mc.bin && echo __AMDGPU_FIRMWARE__\n"
        "find /usr/lib/modules/$(uname -r) -name 'amdgpu.ko*' | grep -q . && echo __AMDGPU_MODULE__\n"
        "grep -q 'amdgpu.ko' /lib/modules/$(uname -r)/modules.dep 2>/dev/null && echo __AMDGPU_DEPMOD__\n"
        "test -x /usr/bin/Xorg && test -x /usr/bin/kelp-startx && test -x /usr/bin/glxcheck && echo __X11_DESKTOP__\n"
        "test -x /etc/kelp/hw-probe.sh && echo __HW_PROBE_OK__\n"
        "i=0; while [ $i -lt 15 ] && [ ! -e /run/kelp-hw-probe.done ]; do sleep 1; i=$((i+1)); done; [ -e /run/kelp-hw-probe.done ] && echo __HW_PROBE_DONE__\n"
        "for p in linux-firmware-iwlwifi linux-firmware-rtw88 wpa_supplicant libnl; do grep -q \"^$p \" /tmp/dive-list.txt && echo '__WIFI_''PKG__' \"$p\" || echo '__WIFI_''PKG_MISSING__' \"$p\"; done\n"
        "printf 'iwl-fw-count=%s\\n' \"$(ls /lib/firmware/iwlwifi-*.ucode /lib/firmware/iwlwifi-*.pnvm 2>/dev/null | wc -l)\"\n"
        "test -s /lib/firmware/rtw88/rtw8822b_fw.bin && echo '__RTW_''FW__'\n"
        "test -x /usr/sbin/wpa_supplicant && test -x /usr/sbin/wpa_cli && test -x /usr/sbin/wpa_passphrase && test -f /etc/wpa_supplicant/wpa_supplicant.conf.example && echo '__WIFI_''WPA__'\n"
        "for m in iwlwifi iwlmvm iwlmld iwldvm rtw88_core rtw88_usb rtw88_8822b rtw88_8822bu; do find /usr/lib/modules/$(uname -r) -name \"$m.ko*\" | grep -q . && echo '__WIFI_''MOD__' \"$m\" || echo '__WIFI_''MOD_MISSING__' \"$m\"; done\n"
        "test -x /usr/bin/kelp-netd && test -x /usr/bin/kelp-net && test -x /etc/kelp/udhcpc.script && grep -q '/usr/bin/kelp-netd' /etc/kelp/services.toml && echo __NET_OK__\n"
        "echo __TEST_DONE__\n"
    )
    ok, out, err = run_vm(boot_extra, check_script, 180, 90, login=("root", "testroot"))
    if not ok:
        return fail(f"installed boot: {err}", out, log_path)
    save_log(log_path, out)
    text = out.decode(errors="replace")
    checks = [
        ("kelp-test", "hostname"),
        ("PARTUUID=", "fstab PARTUUID"),
        ("root=PARTUUID=", "kernel root=PARTUUID"),
        ("0", "root uid"),
        ("root:$6$", "root password uses SHA-512 crypt"),
        ("-rw-------", "/etc/shadow is mode 0600"),
        ("tester:x:1000:1000", "user passwd entry"),
        ("tester:$6$", "user password uses SHA-512 crypt"),
        ("drwx------", "user home mode 0700"),
        ("1000", "su tester uid"),
        ("__SKEL_OK__", "skeleton copied recursively into user home"),
        ("1000:1000 755 /home/tester/.icewm/startup", "user IceWM startup copied and executable"),
        ("1000:1000 644 /home/tester/.config/underterm/config", "user underterm config copied"),
        ("__RICE_OK__", "KelpAurora rice copied into user home"),
        ("__BOOT_MOUNTED__", "/boot mounted with limine.conf"),
        ("kelp-install ", "installer version"),
        ("kelp-install-gui 0.4.0", "GUI installer version"),
        ("Kelp performance profile: performance", "installed performance profile"),
        ("swappiness      : 100", "performance swappiness status"),
        ("swappiness=100", "installed swappiness=100"),
        ("thp=[always]", "installed transparent hugepages always"),
        ("split_lock_mitigate=compiled-out", "installed split-lock/bus-lock detection compiled out"),
        ("Kelp zram swap", "installed zram status"),
        ("__TOOLS_OK__", "perf/zram/bench/GUI tools installed"),
        ("__ROOT_RICE_OK__", "root KelpAurora rice installed"),
        ("__AMDGPU_FIRMWARE__", "AMDGPU Polaris firmware installed"),
        ("__AMDGPU_MODULE__", "AMDGPU kernel module installed"),
        ("__AMDGPU_DEPMOD__", "AMDGPU module in /lib/modules modules.dep"),
        ("__X11_DESKTOP__", "Xorg/kelp-startx/glxcheck installed"),
        ("__HW_PROBE_OK__", "hw-probe script installed"),
        ("__HW_PROBE_DONE__", "background hardware probe completed"),
        ("__WIFI_PKG__ linux-firmware-iwlwifi", "Intel Wi-Fi firmware package installed"),
        ("__WIFI_PKG__ linux-firmware-rtw88", "Realtek rtw88 firmware package installed"),
        ("__WIFI_PKG__ wpa_supplicant", "wpa_supplicant package installed"),
        ("__WIFI_PKG__ libnl", "libnl package installed"),
        ("iwl-fw-count=51", "Intel Wi-Fi firmware set installed"),
        ("__RTW_FW__", "RTL8822BU firmware installed"),
        ("__WIFI_WPA__", "wpa_supplicant tools and example config installed"),
        ("__WIFI_MOD__ iwlwifi", "iwlwifi module installed"),
        ("__WIFI_MOD__ iwlmvm", "iwlmvm module installed"),
        ("__WIFI_MOD__ iwlmld", "iwlmld module installed"),
        ("__WIFI_MOD__ iwldvm", "iwldvm module installed"),
        ("__WIFI_MOD__ rtw88_core", "rtw88 core module installed"),
        ("__WIFI_MOD__ rtw88_usb", "rtw88 USB module installed"),
        ("__WIFI_MOD__ rtw88_8822b", "rtw88 8822B chipset module installed"),
        ("__WIFI_MOD__ rtw88_8822bu", "rtw88 8822BU USB module installed"),
        ("__NET_OK__", "kelp-netd/kelp-net/udhcpc.script installed and service wired"),
    ]
    if not relaxed:
        checks.extend(
            [
                ("/dev/zram0", "zram swap active"),
                ("swap            : active", "zram status active"),
                ("kelp-base", "installed package list"),
                ("kelp-net", "installed network manager package"),
                ("-kelp", "kernel release suffix"),
            ]
        )
    out_lines = [line.rstrip("\r") for line in text.splitlines()]
    for needle, label in checks:
        found = needle in out_lines if (
            needle.startswith("__") and needle.endswith("__")
        ) else needle in text
        if not found:
            return fail(f"missing {label} ({needle!r})", out, log_path)
    for line in out_lines:
        if line.startswith("__BAD_PACKAGE__"):
            return fail(f"forbidden dev/optional package installed ({line})", out, log_path)
        if line.startswith("__OPTIONAL_PRESENT__"):
            return fail(f"optional package binary present ({line})", out, log_path)
        if line.startswith("__WIFI_PKG_MISSING__"):
            return fail(f"Wi-Fi package missing from installed system ({line})", out, log_path)
        if line.startswith("__WIFI_MOD_MISSING__"):
            return fail(f"Wi-Fi kernel module missing from installed system ({line})", out, log_path)
    print(f"install-test: {mode} PASSED (kvm={kvm})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
