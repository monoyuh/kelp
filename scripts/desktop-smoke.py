#!/usr/bin/env python3
"""Boot the Kelp live ISO in QEMU and verify the X11/Kelp WM desktop starts.

Starts `kelp-startx` on tty1 from the serial shell, waits for Xorg/Kelp WM and
the underterm startup terminal, then checks Xorg log for fatal errors and
captures a framebuffer screenshot via the QEMU monitor.

Usage: desktop-smoke.py ISO [LOG] [SCREENSHOT]
"""
import os
import re
import select
import socket
import subprocess
import sys
import time


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    iso = sys.argv[1]
    log_path = sys.argv[2] if len(sys.argv) > 2 else "build/desktop-smoke.log"
    screenshot = sys.argv[3] if len(sys.argv) > 3 else "build/desktop-smoke.ppm"
    mon_sock = os.path.join(os.path.dirname((log_path)), f"desktop-smoke-{os.getpid()}.sock")
    try:
        os.unlink(mon_sock)
    except FileNotFoundError:
        pass

    qemu = [
        "qemu-system-x86_64",
        "-m", "1024M", "-smp", "2", "-cpu", "max",
        "-cdrom", iso, "-boot", "d",
        "-vga", "std",
        "-display", "none",
        "-serial", "stdio",
        "-monitor", f"unix:{mon_sock},server=on,wait=off",
        "-no-reboot",
        "-nic", "user,model=e1000",
    ]
    print("desktop smoke: " + " ".join(qemu))
    proc = subprocess.Popen(qemu, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    out = bytearray()

    def marker_seen(until):
        # Shell input is echoed back on the serial line, so a substring test
        # would match the echoed `echo __DESK_DONE__` command before it runs.
        # Require __MARKERS__ to be complete output lines of their own.
        if not until.startswith(b"__"):
            return until in out
        return re.search(rb"(?m)^" + re.escape(until) + rb"\r?$", bytes(out)) is not None

    def pump(until, deadline):
        def done():
            return until is None or marker_seen(until)

        while time.time() < deadline:
            remaining = max(0.0, deadline - time.time())
            r, _, _ = select.select([proc.stdout], [], [], min(0.2, remaining))
            if r:
                chunk = os.read(proc.stdout.fileno(), 4096)
                if not chunk:
                    return done()
                out.extend(chunk)
                if done():
                    return True
            elif proc.poll() is not None:
                return done()
        return done()

    def send(text):
        proc.stdin.write(text.encode())
        proc.stdin.flush()

    def hmp(cmd):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        for _ in range(50):
            try:
                s.connect(mon_sock)
                break
            except OSError:
                time.sleep(0.1)
        else:
            return ""
        s.settimeout(2)
        time.sleep(0.2)
        try:
            s.recv(4096)
        except OSError:
            pass
        s.sendall((cmd + "\n").encode())
        time.sleep(0.5)
        data = b""
        try:
            while True:
                chunk = s.recv(4096)
                if not chunk:
                    break
                data += chunk
        except OSError:
            pass
        s.close()
        return data.decode(errors="replace")

    def finish(code, msg):
        text = out.decode(errors="replace")
        os.makedirs(os.path.dirname(log_path) or ".", exist_ok=True)
        with open(log_path, "w") as f:
            f.write(text)
        if proc.poll() is None:
            proc.kill()
        proc.wait()
        if code:
            print(f"desktop smoke: FAILED: {msg}", file=sys.stderr)
            print("---- serial log (tail) ----", file=sys.stderr)
            print(text[-6000:], file=sys.stderr)
        else:
            print(msg)
        return code

    try:
        if not pump(b"kelp-init: boot complete", time.time() + 240):
            return finish(1, "system did not boot")
        time.sleep(1.5)
        send(
            "\n"
            "echo __DESK_BEGIN__\n"
            "ls -l /dev/fb0 /dev/dri 2>&1\n"
            "ls -l /dev/input 2>&1\n"
            # BusyBox ash's command -v only reports its first argument.
            "for c in Xorg startx xinit kelp-wm underterm fastfetch kelp-startx kelp-install-gui kelp-perf kelp-zram kelp-bench; do printf '%s: ' \"$c\"; command -v \"$c\" || echo MISSING; done\n"
            "for c in flatpak firefox dmenu rofi; do command -v \"$c\" >/dev/null 2>&1 && echo '__OPT''IONAL_PRESENT__' \"$c\"; done\n"
            "(sh -c 'exec </dev/tty1 >/tmp/kelp-startx.log 2>&1; exec /usr/bin/kelp-startx') &\n"
            "echo __DESK_STARTED__\n"
        )
        if not pump(b"__DESK_STARTED__", time.time() + 30):
            return finish(1, "could not launch kelp-startx")
        send(
            "i=0\n"
            "while [ \"$i\" -lt 45 ]; do\n"
            # underterm sets its process name (comm) to undtrm via prctl.
            "  if [ -S /tmp/.X11-unix/X0 ] && cat /proc/[0-9]*/comm 2>/dev/null | grep -q '^kelp-wm$' && cat /proc/[0-9]*/comm 2>/dev/null | grep -qE '^(undtrm|underterm)'; then break; fi\n"
            "  sleep 1; i=$((i+1))\n"
            "done\n"
            "echo __DESK_READY__\n"
        )
        if not pump(b"__DESK_READY__", time.time() + 60):
            return finish(1, "X11 desktop did not become ready")
        send(
            "echo __DESK_CHECK__\n"
            "cat /tmp/kelp-startx.log\n"
            "cat /tmp/.xinitrc.log 2>/dev/null\n"
            "ls -l /usr/share/icewm/themes/KelpAurora/default.theme /root/.icewm/theme /root/.icewm/keys /root/.icewm/preferences /root/.icewm/menu 2>&1\n"
            "test -s /usr/share/icewm/themes/KelpAurora/default.theme && grep -q KelpAurora /root/.icewm/theme && echo __AURORA_PRESENT__\n"
            "ls -la /tmp/.X11-unix 2>&1\n"
            "ls -l /var/log/Xorg.*.log 2>&1\n"
            "grep -E '^(\\[[^]]*\\] )?\\(EE\\)|Fatal server error' /var/log/Xorg.0.log 2>/dev/null\n"
            "grep -E 'modesetting|fbdev|Using config file' /var/log/Xorg.0.log 2>/dev/null | head -8\n"
            "echo ---procs---\n"
            # startx execs /usr/bin/X (a symlink to Xorg), so the server's comm is X.
            "for p in /proc/[0-9]*; do echo \"${p##*/} $(stat -c %u \"$p\" 2>/dev/null) $(cat \"$p/comm\" 2>/dev/null)\"; done | grep -E ' (X|Xorg|kelp-wm|undtrm|underterm|startx|xinit)' | grep -v grep\n"
            "echo ---glx---\n"
            "DISPLAY=:0 XAUTHORITY=/root/.Xauthority /usr/bin/glxcheck 2>&1\n"
            "echo __DESK_DONE__\n"
        )
        if not pump(b"__DESK_DONE__", time.time() + 30):
            return finish(1, "desktop check commands did not finish")
        time.sleep(0.5)
        os.makedirs(os.path.dirname(screenshot) or ".", exist_ok=True)
        try:
            os.unlink(screenshot)
        except FileNotFoundError:
            pass
        hmp(f"screendump {os.path.abspath(screenshot)}")
        send("poweroff -f\n")
        end = time.time() + 15
        while time.time() < end and proc.poll() is None:
            pump(None, time.time() + 0.2)
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()

    text = out.decode(errors="replace")
    os.makedirs(os.path.dirname(log_path) or ".", exist_ok=True)
    with open(log_path, "w") as f:
        f.write(text)
    lines = [line.rstrip("\r") for line in text.splitlines()]
    try:
        start = lines.index("__DESK_BEGIN__")
        end = lines.index("__DESK_DONE__", start + 1)
    except ValueError:
        print(f"desktop smoke: FAILED: markers missing\n{text[-6000:]}", file=sys.stderr)
        return 1
    session = "\n".join(lines[start + 1:end])
    checks = [
        ("/usr/bin/Xorg", "Xorg installed"),
        ("/usr/bin/kelp-wm", "Kelp WM installed"),
        ("/usr/bin/underterm", "underterm installed"),
        ("/usr/bin/kelp-install-gui", "GUI installer installed"),
        ("/usr/bin/kelp-perf", "kelp-perf installed"),
        ("/usr/bin/kelp-zram", "kelp-zram installed"),
        ("/usr/bin/kelp-bench", "kelp-bench installed"),
        ("__AURORA_PRESENT__", "KelpAurora theme installed and selected"),
        ("__DESK_READY__", "desktop session became ready"),
        ("/tmp/.X11-unix/X0", "X display :0 socket"),
        ("crw-rw-rw-", "device node permissions relaxed"),
        ("glxcheck: OK", "GLX context and render succeeded"),
    ]
    session_lines = {line.strip() for line in session.splitlines()}
    for needle, label in checks:
        found = needle in session_lines if needle.startswith("__") else needle in session
        if not found:
            print(f"desktop smoke: FAILED: missing {label} ({needle!r})", file=sys.stderr)
            print("---- serial log (tail) ----", file=sys.stderr)
            print(text[-6000:], file=sys.stderr)
            return 1
    for line in session.splitlines():
        if line.startswith("__OPTIONAL_PRESENT__"):
            print(f"desktop smoke: FAILED: optional package present ({line})", file=sys.stderr)
            print("---- serial log (tail) ----", file=sys.stderr)
            print(text[-6000:], file=sys.stderr)
            return 1
    # Xorg prefixes log lines with "[  123.456] "; strip that before matching.
    plain_session = [re.sub(r"^\[\s*\d+(?:\.\d+)?\]\s*", "", line)
                     for line in session.splitlines()]
    bad = [line for line in plain_session
           if line.startswith("(EE)") or line.startswith("Fatal server error")]
    if bad:
        print("desktop smoke: FAILED: Xorg reported errors:", file=sys.stderr)
        for line in bad[:20]:
            print("  " + line, file=sys.stderr)
        print("---- serial log (tail) ----", file=sys.stderr)
        print(text[-6000:], file=sys.stderr)
        return 1
    # Parse the process table instead of matching substrings anywhere in the
    # echoed shell session, which would otherwise pass on the command text.
    try:
        pbegin = lines.index("---procs---", start)
        pend = lines.index("---glx---", pbegin)
        proc_lines = lines[pbegin + 1:pend]
    except ValueError:
        proc_lines = []
    found = {"Xorg": False, "kelp-wm": False, "underterm": False}
    for line in proc_lines:
        parts = line.split(None, 2)
        if len(parts) < 3 or not parts[0].isdigit() or parts[1] != "0":
            continue
        comm = parts[2].strip()
        if comm == "X" or comm.startswith("Xorg"):
            found["Xorg"] = True
        if comm == "kelp-wm":
            found["kelp-wm"] = True
        if comm == "undtrm" or comm.startswith("underterm"):
            found["underterm"] = True
    for name, ok in found.items():
        if not ok:
            print(f"desktop smoke: FAILED: {name} not running as root", file=sys.stderr)
            print("---- serial log (tail) ----", file=sys.stderr)
            print(text[-6000:], file=sys.stderr)
            return 1
    if not os.path.exists(screenshot) or os.path.getsize(screenshot) == 0:
        print("desktop smoke: FAILED: no framebuffer screenshot", file=sys.stderr)
        return 1
    # Until the workflow has a dedicated non-root X step, run it from here.
    # Keep its log under build/smoke*.log so the existing upload captures it.
    nonroot_script = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                  "nonroot-x-smoke.py")
    nonroot_log = os.path.join(os.path.dirname(log_path) or ".", "smoke-nonroot.log")
    rc = subprocess.run([sys.executable, nonroot_script, iso, nonroot_log]).returncode
    if rc != 0:
        print("desktop smoke: FAILED: non-root X11 smoke failed", file=sys.stderr)
        return 1
    print(f"desktop smoke: PASSED (log {log_path}, screenshot {screenshot})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
