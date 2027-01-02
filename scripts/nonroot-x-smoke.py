#!/usr/bin/env python3
"""Boot the Kelp live ISO and verify a non-root user can start X11 on a VT.

The live image normally only has root, so this creates a throwaway uid 1000
user with the package skeleton, launches kelp-startx on tty2 through a fresh
session and controlling tty (the way getty/login does), and checks that the
X server runs as that user, logs under ~/.local/state/xorg and serves :0.

Usage: nonroot-x-smoke.py ISO [LOG]
"""
import os
import re
import select
import subprocess
import sys
import time


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    iso = sys.argv[1]
    log_path = sys.argv[2] if len(sys.argv) > 2 else "build/nonroot-x.log"

    qemu = [
        "qemu-system-x86_64",
        "-m", "1024M", "-smp", "2", "-cpu", "max",
        "-cdrom", iso, "-boot", "d",
        "-vga", "std",
        "-display", "none",
        "-serial", "stdio",
        "-monitor", "none",
        "-no-reboot",
        "-nic", "none",
    ]
    print("nonroot-x smoke: " + " ".join(qemu))
    proc = subprocess.Popen(qemu, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    out = bytearray()

    def marker_seen(until):
        if not until.startswith(b"__"):
            return until in out
        return re.search(rb"(?m)^" + re.escape(until) + rb"\r?$", bytes(out)) is not None

    def pump(until, deadline):
        while time.time() < deadline:
            remaining = max(0.0, deadline - time.time())
            ready, _, _ = select.select([proc.stdout], [], [], min(0.2, remaining))
            if ready:
                chunk = os.read(proc.stdout.fileno(), 4096)
                if not chunk:
                    return False
                out.extend(chunk)
                if until is not None and marker_seen(until):
                    return True
            elif proc.poll() is not None:
                return until is not None and marker_seen(until)
        return until is not None and marker_seen(until)

    def send(text):
        proc.stdin.write(text.encode())
        proc.stdin.flush()

    try:
        if not pump(b"kelp-init: boot complete", time.time() + 240):
            print("nonroot-x smoke: FAILED: system did not boot", file=sys.stderr)
            return 1
        time.sleep(1.5)
        send(
            "\n"
            "echo __NR_BEGIN__\n"
            "command -v setsid su startx Xorg kelp-startx\n"
            "ls -l /dev/tty2 /dev/dri/card0 /dev/fb0 2>&1\n"
            "mkdir -p /home/tester\n"
            "cp -a /etc/skel/. /home/tester/\n"
            "chown -R 1000:1000 /home/tester\n"
            "chmod 700 /home/tester\n"
            "grep -q '^tester:' /etc/passwd || echo 'tester:x:1000:1000:Kelp User:/home/tester:/bin/sh' >> /etc/passwd\n"
            "grep -q '^tester:' /etc/group || echo 'tester:x:1000:' >> /etc/group\n"
            "grep -q '^tester:' /etc/shadow || echo 'tester:*:20000:0:99999:7:::' >> /etc/shadow\n"
            "su tester -c 'HOME=/home/tester; export HOME; id; ls -l \"$HOME/.icewm/startup\" \"$HOME/.config/underterm/config\"'\n"
            "setsid sh -c 'exec </dev/tty2 >/tmp/tester-x.log 2>&1; exec su tester -c \"HOME=/home/tester; export HOME; cd /home/tester; exec /usr/bin/kelp-startx\"' &\n"
            "echo __NR_STARTED__\n"
        )
        if not pump(b"__NR_STARTED__", time.time() + 30):
            print("nonroot-x smoke: FAILED: could not launch kelp-startx", file=sys.stderr)
            return 1
        send(
            "i=0\n"
            "while [ \"$i\" -lt 45 ]; do\n"
            # underterm sets its process name (comm) to undtrm via prctl.
            "  if [ -S /tmp/.X11-unix/X0 ] && cat /proc/[0-9]*/comm 2>/dev/null | grep -q '^kelp-wm$' && cat /proc/[0-9]*/comm 2>/dev/null | grep -qE '^(undtrm|underterm)'; then break; fi\n"
            "  sleep 1; i=$((i+1))\n"
            "done\n"
            "echo __NR_READY__\n"
        )
        if not pump(b"__NR_READY__", time.time() + 60):
            print("nonroot-x smoke: FAILED: X11 session did not become ready",
                  file=sys.stderr)
            return 1
        send(
            "echo __NR_CHECK__\n"
            "echo ---startx-log---\n"
            "cat /tmp/tester-x.log 2>&1\n"
            "echo ---xorg-log---\n"
            "cat /home/tester/.local/state/xorg/Xorg.0.log 2>&1\n"
            "echo ---x11-sockets---\n"
            "ls -la /tmp/.X11-unix 2>&1\n"
            "echo ---xauth---\n"
            "ls -la /home/tester/.Xauthority 2>&1\n"
            "echo ---procs---\n"
            # startx execs /usr/bin/X (a symlink to Xorg), so the server's comm is X.
            "for p in /proc/[0-9]*; do echo \"${p##*/} $(stat -c %u \"$p\" 2>/dev/null) $(cat \"$p/comm\" 2>/dev/null)\"; done | grep -E ' (X|Xorg|kelp-wm|undtrm|underterm|startx|xinit)' | grep -v grep\n"
            "echo ---errors---\n"
            "grep -E '^(\\[[^]]*\\] )?\\(EE\\)|Fatal server error' /home/tester/.local/state/xorg/Xorg.0.log 2>/dev/null\n"
            "echo ---glx---\n"
            "su tester -c 'HOME=/home/tester; export HOME; DISPLAY=:0 XAUTHORITY=/home/tester/.Xauthority /usr/bin/glxcheck' 2>&1\n"
            "echo __NR_DONE__\n"
        )
        if not pump(b"__NR_DONE__", time.time() + 30):
            print("nonroot-x smoke: FAILED: check commands did not finish", file=sys.stderr)
            return 1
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
        begin = lines.index("__NR_BEGIN__")
        done = lines.index("__NR_DONE__", begin + 1)
    except ValueError:
        print("nonroot-x smoke: FAILED: markers missing", file=sys.stderr)
        print(text[-6000:], file=sys.stderr)
        return 1
    session = "\n".join(lines[begin + 1:done])

    # Split out the Xorg log so server errors can be checked there rather
    # than matching command echoes in the setup output.
    try:
        xbegin = lines.index("---xorg-log---", begin)
        xend = lines.index("---x11-sockets---", xbegin)
        xorg_log = lines[xbegin + 1:xend]
    except ValueError:
        xorg_log = []

    fail = False
    if "/tmp/.X11-unix/X0" not in session:
        print("nonroot-x smoke: FAILED: no :0 X11 socket", file=sys.stderr)
        fail = True
    if "X.Org X Server" not in "\n".join(xorg_log):
        print("nonroot-x smoke: FAILED: non-root Xorg log missing", file=sys.stderr)
        fail = True
    # Xorg prefixes log lines with "[  123.456] "; strip that before matching.
    plain_log = [re.sub(r"^\[\s*\d+(?:\.\d+)?\]\s*", "", line)
                 for line in xorg_log]
    bad = [line for line in plain_log
           if line.startswith("Fatal server error")
           or line.startswith("(EE)")
           or "_XSERVTransmkdir: ERROR" in line]
    if bad:
        print("nonroot-x smoke: FAILED: Xorg reported errors:", file=sys.stderr)
        for line in bad[:20]:
            print("  " + line, file=sys.stderr)
        fail = True
    if "glxcheck: OK" not in session:
        print("nonroot-x smoke: FAILED: non-root GLX check failed", file=sys.stderr)
        fail = True
    try:
        pbegin = lines.index("---procs---", begin)
        pend = lines.index("---errors---", pbegin)
        proc_lines = lines[pbegin + 1:pend]
    except ValueError:
        proc_lines = []
    found = {"Xorg": False, "kelp-wm": False, "underterm": False}
    for line in proc_lines:
        parts = line.split(None, 2)
        if len(parts) < 3 or not parts[0].isdigit() or parts[1] != "1000":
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
            print(f"nonroot-x smoke: FAILED: {name} not running as uid 1000",
                  file=sys.stderr)
            fail = True
    if fail:
        print("---- serial log (tail) ----", file=sys.stderr)
        print(text[-6000:], file=sys.stderr)
        return 1
    print(f"nonroot-x smoke: PASSED (log {log_path})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
