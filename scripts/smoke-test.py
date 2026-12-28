#!/usr/bin/env python3
"""Boot the Peregrine live ISO in QEMU and test it end to end over serial.

The initramfs carries the whole userland, so booting means the kernel runs
peregrine-init (PID 1), which runs /etc/peregrine/rc and starts the ttyS0
shell from /etc/peregrine/services.toml. This script waits for boot, types
commands into that shell, and asserts on their output.

Usage: smoke-test.py ISO [LOG]
"""
import os
import select
import subprocess
import sys
import time


def fail(msg, output):
    print(f"smoke test: FAILED: {msg}", file=sys.stderr)
    tail = output[-6000:].decode(errors="replace") if isinstance(output, bytes) else output[-6000:]
    sys.stderr.write("---- serial log (tail) ----\n" + tail + "\n---------------------------\n")
    return 1


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    iso = sys.argv[1]
    log_path = sys.argv[2] if len(sys.argv) > 2 else None
    mem = os.environ.get("SMOKE_MEM", "512M")
    timeout = float(os.environ.get("SMOKE_TIMEOUT", "240"))

    qemu = [
        "qemu-system-x86_64",
        "-m", mem,
        "-smp", "2",
        "-cpu", "max",
        "-cdrom", iso,
        "-boot", "d",
        "-display", "none",
        "-serial", "stdio",
        "-monitor", "none",
        "-nic", "none",
        "-no-reboot",
    ]
    print("smoke test: " + " ".join(qemu))
    proc = subprocess.Popen(
        qemu, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT
    )
    output = bytearray()

    def pump(until, deadline):
        """Read serial output until `until` appears or the deadline passes."""
        while time.time() < deadline:
            remaining = max(0.0, deadline - time.time())
            ready, _, _ = select.select([proc.stdout], [], [], min(0.2, remaining))
            if ready:
                chunk = os.read(proc.stdout.fileno(), 4096)
                if not chunk:
                    return False
                output.extend(chunk)
                if until is not None and until in output:
                    return True
            elif proc.poll() is not None:
                return until is not None and until in output
        return until is not None and until in output

    def send(text):
        proc.stdin.write(text.encode())
        proc.stdin.flush()

    boot_deadline = time.time() + timeout
    if not pump(b"peregrine-init: boot complete", boot_deadline):
        proc.kill()
        return fail("system did not reach 'peregrine-init: boot complete'", output)

    # Give getty a moment to hand the tty to /bin/sh, then run the checks in
    # the live shell. Lines echoed by the tty include the prompt, so the
    # markers are recognized as standalone output lines.
    time.sleep(1.5)
    send(
        "\n"
        "echo __SMOKE_BEGIN__\n"
        "cat /etc/os-release\n"
        "uname -r\n"
        "dive --version\n"
        "peregrine-install --version\n"
        "dive list\n"
        "free -m\n"
        "echo __SMOKE_DONE__\n"
    )
    if not pump(b"__SMOKE_DONE__", time.time() + 30):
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
    lines = [line.rstrip("\r") for line in text.splitlines()]
    try:
        begin = lines.index("__SMOKE_BEGIN__")
        done = lines.index("__SMOKE_DONE__", begin + 1)
    except ValueError:
        return fail("markers not found as standalone lines", output)
    session = "\n".join(lines[begin + 1 : done])

    checks = [
        ('NAME="Peregrine Linux"', "os-release NAME"),
        ("ID=peregrine", "os-release ID"),
        ("peregrine-init: boot complete", "init boot complete"),
        ("-peregrine", "kernel release suffix"),
        ("dive ", "dive --version"),
        ("peregrine-install ", "peregrine-install --version"),
        ("glibc", "glibc installed"),
        ("busybox", "busybox installed"),
        ("peregrine-init", "peregrine-init installed"),
        ("peregrine-base", "peregrine-base installed"),
        ("kernel", "kernel installed"),
    ]
    for needle, label in checks:
        haystack = text if label == "init boot complete" else session
        if needle not in haystack:
            return fail(f"missing {label} ({needle!r}) in smoke output", output)

    # Report the memory picture for the record (512M machine, live ramfs).
    for line in lines[begin + 1 : done]:
        if "Mem:" in line:
            print("smoke test: " + line.strip())

    elapsed = time.time() - (boot_deadline - timeout)
    print(f"smoke test: PASSED ({elapsed:.1f}s total)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
