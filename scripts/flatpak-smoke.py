#!/usr/bin/env python3
"""Install the opt-in Flatpak stack inside a booted Kelp live ISO and run it.

This is the end-to-end check for the optional Flatpak repository stack. The
live ISO deliberately does *not* contain Flatpak, so the test boots the normal
image with user-mode networking, uses ``dive`` to fetch and install the
published ``flatpak`` package (and its dependency closure) from the pkg-repo
branch, and then exercises the CLI and the bubblewrap sandbox helper.

It mirrors smoke-test.py's serial harness but gives the tmpfs rootfs more RAM
and allows long deadlines for the download/extract phase.

With --repo DIR the freshly built repository directory is served to the guest
over QEMU's host gateway (10.0.2.2) and written to /etc/dive/repos.conf, so the
test installs this CI run's packages instead of whatever is currently published
on the pkg-repo branch. Without it the guest uses dive's default repository.

Usage: flatpak-smoke.py [--repo DIR] ISO [LOG]

Environment:
  SMOKE_MEM        QEMU memory (default 2048M)
  SMOKE_TIMEOUT    Boot timeout seconds (default 300)
  ADD_TIMEOUT      dive add timeout seconds (default 1200)
"""

import functools
import http.server
import os
import re
import select
import subprocess
import sys
import threading
import time


# Guest shell snippets. Each phase ends with a unique __FP_*_DONE__ marker that
# the serial pump waits for. Keep these POSIX-/busybox-sh compatible.
NET_CMDS = (
    "echo __FP_NET_BEGIN__\n"
    "i=0; while [ $i -lt 40 ]; do "
    "ip -4 addr show dev eth0 2>/dev/null | grep -q '10\\.0\\.2\\.15' && break; "
    "sleep 1; i=$((i+1)); done\n"
    "ip -4 addr show dev eth0 2>/dev/null | grep inet || echo __FP_NO_INET__\n"
    "cat /etc/resolv.conf 2>/dev/null\n"
    "echo __FP_NET_DONE__\n"
)

def repo_cmds(url: str) -> str:
    return (
        "echo __FP_REPO_BEGIN__\n"
        "mkdir -p /etc/dive\n"
        "printf '%s\\n' '" + url + "' > /etc/dive/repos.conf\n"
        "cat /etc/dive/repos.conf\n"
        "echo __FP_REPO_DONE__\n"
    )


SYNC_CMDS = (
    "echo __FP_SYNC_BEGIN__\n"
    "dive sync > /tmp/fp-sync.log 2>&1\n"
    "echo __FP_SYNC_RC=$?\n"
    "tail -n 20 /tmp/fp-sync.log\n"
    "echo __FP_SYNC_DONE__\n"
)

ADD_CMDS = (
    "echo __FP_ADD_BEGIN__\n"
    "rc=1\n"
    "n=1\n"
    "while [ $n -le 3 ]; do\n"
    "  echo \"__FP_ADD_ATTEMPT__ $n\"\n"
    "  if dive add flatpak > /tmp/fp-add.log 2>&1; then "
    "rc=0; echo __FP_ADD_OK__; break; fi\n"
    "  echo \"__FP_ADD_RETRY__ $n\"\n"
    "  tail -n 25 /tmp/fp-add.log\n"
    "  n=$((n+1))\n"
    "  sleep 3\n"
    "done\n"
    "echo \"__FP_ADD_RC=$rc\"\n"
    "tail -n 30 /tmp/fp-add.log\n"
    "echo __FP_ADD_DONE__\n"
)

VERIFY_CMDS = (
    "echo __FP_VERIFY_BEGIN__\n"
    "dive list > /tmp/fp-list.log 2>&1\n"
    "grep -q '^flatpak ' /tmp/fp-list.log && echo __FP_LIST_FLATPAK__\n"
    "grep -q '^bubblewrap ' /tmp/fp-list.log && echo __FP_LIST_BWRAP__\n"
    "echo -n 'flatpak-version='; flatpak --version 2>&1; echo \" fp_rc=$?\"\n"
    "echo -n 'bwrap-version='; bwrap --version 2>&1; echo \" bwrap_rc=$?\"\n"
    "xdg-dbus-proxy --version 2>&1 | head -n 1\n"
    "flatpak --user remotes > /tmp/fp-remotes.log 2>&1; "
    "echo \"__FP_REMOTES_RC=$?\"; cat /tmp/fp-remotes.log\n"
    "flatpak --help >/dev/null 2>&1; echo \"__FP_HELP_RC=$?\"\n"
    "bwrap --ro-bind / / --dev /dev --proc /proc --die-with-parent "
    "echo __FP_BWRAP_OK__ > /tmp/fp-bwrap.log 2>&1; "
    "echo \"__FP_BWRAP_RC=$?\"; cat /tmp/fp-bwrap.log\n"
    "grep -q '^fpuser:' /etc/passwd || "
    "echo 'fpuser:x:1000:1000:Flatpak User:/tmp:/bin/sh' >> /etc/passwd\n"
    "su fpuser -c '/usr/bin/bwrap --ro-bind / / --dev /dev --proc /proc "
    "--die-with-parent /bin/echo __FP_BWRAP_USER_OK__' "
    "> /tmp/fp-bwrap-user.log 2>&1; "
    "echo \"__FP_BWRAP_USER_RC=$?\"; cat /tmp/fp-bwrap-user.log\n"
    "echo __FP_VERIFY_DONE__\n"
)


def start_repo_server(repo_dir):
    """Serve repo_dir on a loopback port reachable by the guest via 10.0.2.2."""
    if not os.path.isfile(os.path.join(repo_dir, "index.json")):
        raise ValueError(f"{repo_dir} does not contain index.json")

    class QuietHandler(http.server.SimpleHTTPRequestHandler):
        def log_message(self, format, *args):
            pass

    handler = functools.partial(QuietHandler, directory=os.path.abspath(repo_dir))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, server.server_address[1]


def main() -> int:
    args = sys.argv[1:]
    repo_dir = os.environ.get("SMOKE_REPO_DIR")
    if args and args[0] == "--repo":
        if len(args) < 2:
            print(__doc__, file=sys.stderr)
            return 2
        repo_dir = args[1]
        args = args[2:]
    elif args and args[0].startswith("--repo="):
        repo_dir = args[0].split("=", 1)[1]
        args = args[1:]
    if not args or len(args) > 2:
        print(__doc__, file=sys.stderr)
        return 2

    iso = args[0]
    log_path = args[1] if len(args) > 1 else None
    mem = os.environ.get("SMOKE_MEM", "2048M")
    boot_timeout = float(os.environ.get("SMOKE_TIMEOUT", "300"))
    add_timeout = float(os.environ.get("ADD_TIMEOUT", "1200"))

    repo_server = None
    repo_port = None
    if repo_dir:
        try:
            repo_server, repo_port = start_repo_server(repo_dir)
        except (OSError, ValueError) as exc:
            print(f"flatpak-smoke: cannot serve repository: {exc}",
                  file=sys.stderr)
            return 2
        print(f"flatpak-smoke: serving {repo_dir} on 127.0.0.1:{repo_port} "
              "(guest URL http://10.0.2.2:%d)" % repo_port, flush=True)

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
        # User-mode networking gives the guest DHCP + DNS and a route to the
        # public pkg-repo on raw.githubusercontent.com.
        "-nic", "user,model=e1000",
        "-no-reboot",
    ]
    print("flatpak-smoke: " + " ".join(qemu), flush=True)
    try:
        proc = subprocess.Popen(
            qemu, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
    except FileNotFoundError:
        print("flatpak-smoke: qemu-system-x86_64 not found in PATH",
              file=sys.stderr)
        if repo_server is not None:
            repo_server.server_close()
        return 2

    output = bytearray()

    def marker_seen(until):
        if not until.startswith(b"__"):
            return until in output
        return re.search(
            rb"(?m)^" + re.escape(until) + rb"\r?$", bytes(output)
        ) is not None

    def pump(until, deadline):
        while time.time() < deadline:
            remaining = max(0.0, deadline - time.time())
            ready, _, _ = select.select([proc.stdout], [], [], min(0.5, remaining))
            if ready:
                chunk = os.read(proc.stdout.fileno(), 4096)
                if not chunk:
                    return until is None or marker_seen(until)
                output.extend(chunk)
                if until is not None and marker_seen(until):
                    return True
            elif proc.poll() is not None:
                return until is None or marker_seen(until)
        return until is None or marker_seen(until)

    def send(text):
        proc.stdin.write(text.encode())
        proc.stdin.flush()

    def write_log():
        if log_path:
            try:
                with open(log_path, "w") as f:
                    f.write(bytes(output).decode(errors="replace"))
            except OSError as exc:
                print(f"flatpak-smoke: could not write log {log_path}: {exc}",
                      file=sys.stderr)

    failures = []

    def fail(msg):
        print(f"flatpak-smoke: FAILED: {msg}", file=sys.stderr, flush=True)
        failures.append(msg)

    try:
        if not pump(b"kelp-init: boot complete", time.time() + boot_timeout):
            fail("system did not reach 'kelp-init: boot complete'")
        else:
            # Let getty hand the serial line to /bin/sh.
            time.sleep(2.0)
            send("\n")

            send(NET_CMDS)
            if not pump(b"__FP_NET_DONE__", time.time() + 70):
                fail("network phase did not finish")
            write_log()

            if repo_port is not None:
                send(repo_cmds(f"http://10.0.2.2:{repo_port}"))
                if not pump(b"__FP_REPO_DONE__", time.time() + 30):
                    fail("repository configuration phase did not finish")
                write_log()

            send(SYNC_CMDS)
            if not pump(b"__FP_SYNC_DONE__", time.time() + 300):
                fail("dive sync phase did not finish")
            write_log()

            send(ADD_CMDS)
            if not pump(b"__FP_ADD_DONE__", time.time() + add_timeout):
                fail("dive add flatpak phase did not finish in time")
            write_log()

            send(VERIFY_CMDS)
            if not pump(b"__FP_VERIFY_DONE__", time.time() + 180):
                fail("verification phase did not finish")
            write_log()

        # Ask the live system to power off; -no-reboot makes QEMU exit.
        send("poweroff -f\n")
        end = time.time() + 25
        while time.time() < end and proc.poll() is None:
            pump(None, time.time() + 0.5)
        if proc.poll() is None:
            proc.kill()
        proc.wait()
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        if repo_server is not None:
            repo_server.shutdown()
            repo_server.server_close()
        write_log()

    text = bytes(output).decode(errors="replace")
    lines = [line.rstrip("\r") for line in text.splitlines()]

    def section(begin, end):
        try:
            i = lines.index(begin)
            j = lines.index(end, i + 1)
            return "\n".join(lines[i + 1:j])
        except ValueError:
            return ""

    net = section("__FP_NET_BEGIN__", "__FP_NET_DONE__")
    sync = section("__FP_SYNC_BEGIN__", "__FP_SYNC_DONE__")
    add = section("__FP_ADD_BEGIN__", "__FP_ADD_DONE__")
    verify = section("__FP_VERIFY_BEGIN__", "__FP_VERIFY_DONE__")

    if "__FP_NO_INET__" in net or "10.0.2.15" not in net:
        fail("guest did not acquire the QEMU DHCP lease (10.0.2.15)")
    if "nameserver 10.0.2.3" not in net:
        fail("guest did not configure the QEMU DNS server")

    if "__FP_SYNC_RC=0" not in sync:
        fail("dive sync did not succeed")

    if "__FP_ADD_RC=0" not in add or "__FP_ADD_OK__" not in add:
        fail("dive add flatpak did not succeed after retries")

    if "__FP_LIST_FLATPAK__" not in verify:
        fail("flatpak missing from 'dive list' after install")
    if "__FP_LIST_BWRAP__" not in verify:
        fail("bubblewrap missing from 'dive list' after install")
    if "Flatpak 1.18.6" not in verify:
        fail("flatpak --version did not report 1.18.6")
    if "bubblewrap 0.13.1" not in verify:
        fail("bwrap --version did not report 0.13.1")
    if "__FP_REMOTES_RC=0" not in verify:
        fail("'flatpak --user remotes' failed")
    if "__FP_HELP_RC=0" not in verify:
        fail("'flatpak --help' failed")
    if "__FP_BWRAP_OK__" not in verify or "__FP_BWRAP_RC=0" not in verify:
        fail("bubblewrap could not run a sandboxed command")
    if "__FP_BWRAP_USER_OK__" not in verify or \
            "__FP_BWRAP_USER_RC=0" not in verify:
        fail("bubblewrap could not run a sandboxed command as a non-root user")

    if failures:
        tail = text[-6000:]
        sys.stderr.write("---- serial log (tail) ----\n" + tail +
                         "\n---------------------------\n")
        print(f"flatpak-smoke: FAILED ({len(failures)} issue(s))",
              file=sys.stderr)
        return 1

    print("flatpak-smoke: PASSED - flatpak installed via dive and the "
          "CLI/sandbox checks succeeded")
    return 0


if __name__ == "__main__":
    sys.exit(main())
