# Flatpak (optional stack)

Flatpak is ported as an **opt-in** package stack for Kelp. It is built and
published in the binary repository, but it is not installed by the live ISO,
is not part of the default disk install, and does not change the default
Kelp WM/underterm session. Kelp remains glibc-only, X11-only, ALSA-only, and
without systemd, udev, D-Bus or PulseAudio/PipeWire by default.

## Installing

Flatpak and its libraries are ordinary `.prg` packages resolved by `dive`:

```sh
dive sync
dive add flatpak
```

`flatpak` pulls in the required runtime pieces, including:

- the Flatpak CLI, `libflatpak`, helpers and profile/completion files;
- `bubblewrap` (`/usr/bin/bwrap`) and `xdg-dbus-proxy`
  (`/usr/bin/xdg-dbus-proxy`);
- `fuse3` (`libfuse3`, `/usr/bin/fusermount3`, `/usr/sbin/mount.fuse3`);
- `libostree`, `appstream`, `libxmlb`, `libfyaml`, `json-glib`, `gpgme`,
  `libgpg-error`, `libassuan`, `libseccomp`, `libcap`, `libarchive`, `curl`,
  `libxml2`, `xz`, `zstd`, `gdk-pixbuf`, `glib`, `libXau` and the existing
  `xauth` helper. Header-only build packages such as `xorgproto` are staged
  at build time but are not runtime dependencies and are not installed.

The build is deliberately minimal and does not compile a second copy of
bubblewrap, xdg-dbus-proxy or fusermount3 inside Flatpak.

## What is built

The table lists what each recipe stages at build time. As for every Kelp
package, headers and pkg-config files are used only during the build and are
stripped from the shipped `.prg` (see [packaging.md](packaging.md)).

| Package | Pin | Notes |
| --- | --- | --- |
| `xz` | 5.8.5 | `liblzma` shared library, headers and pkg-config only |
| `zstd` | 1.6.0 | `libzstd`, headers, pkg-config, `zstd`/`zstd-frugal` and helper scripts |
| `libcap` | 2.78 | shared `libcap`, `sys/capability.h`, pkg-config; no PAM/Go/libpsx/tools |
| `libseccomp` | 2.6.2 | shared `libseccomp`, headers and pkg-config; no Python bindings/tools/docs |
| `libarchive` | 3.8.12 | shared library, `archive.h`/`archive_entry.h`, pkg-config; OpenSSL+zlib+xz+zstd, no CLI tools |
| `curl` | 8.24.0 | `libcurl` with OpenSSL+zlib and CA bundle `/etc/ssl/certs/ca-certificates.crt`; no CLI/docs, HTTP(S) and file protocols |
| `json-glib` | 1.10.8 | shared library, headers, pkg-config and `json-glib-validate`/`json-glib-format` |
| `libfyaml` | 0.9.6 | shared YAML parser, headers, pkg-config and `fy-tool`; tests/docs off |
| `libxmlb` | 0.3.30 | shared XML database library, headers, pkg-config and `xb-tool` with xz/zstd |
| `appstream` | 1.2.4 | `libappstream` + `appstreamcli`; compose/GIR/Vala/Qt/docs/tests/stemming/systemd off |
| `libgpg-error` | 1.58 | shared library, generated headers, pkg-config and `gpgrt-config`; C only |
| `libassuan` | 3.0.2 | shared library, generated `assuan.h`, pkg-config |
| `gpgme` | 2.0.1 | shared C library, generated `gpgme.h`, pkg-config; bindings/tools/docs off |
| `fuse3` | 3.18.3 | `libfuse3`, `fusermount3`, `mount.fuse3`, `/etc/fuse.conf`; no setuid root, tests, examples or io_uring |
| `bubblewrap` | 0.13.1-1 | `/usr/bin/bwrap` launcher around `/usr/libexec/bubblewrap/bwrap` (libcap; no SELinux/tests/man/completions); launcher handles the live ISO rootfs, see below |
| `xdg-dbus-proxy` | 0.1.9 | `/usr/bin/xdg-dbus-proxy`; tests/man off |
| `libostree` | 2026.8 | shared library, headers, pkg-config; curl/GPGME/OpenSSL/libarchive; no soup/SELinux/Avahi/libmount/systemd/rofiles-fuse |
| `flatpak` | 1.18.6 | CLI, `libflatpak`, portal/session/validator/OCI helpers, D-Bus metadata, triggers, profile scripts and completions; the Python-based `flatpak-bisect`/`flatpak-coredumpctl` helpers are omitted because Kelp ships no Python |

Flatpak is configured with `-Dsystem_bubblewrap=/usr/bin/bwrap`,
`-Dsystem_dbus_proxy=/usr/bin/xdg-dbus-proxy`,
`-Dsystem_fusermount=/usr/bin/fusermount3`, seccomp/xauth/libzstd enabled,
and dconf, malcontent, SELinux, Wayland security-context, systemd, the
system helper, tests, man pages, API docs and GObject introspection
disabled. libostree's e2fsprogs-only e2p/`ext2_fs.h` dependency is replaced
with the equivalent Linux `fs.h` ioctls.

## Runtime caveats

Kelp intentionally does not run systemd, udev, a system D-Bus daemon,
PulseAudio/PipeWire or a systemd user session. Flatpak is therefore usable
as an opt-in local sandboxing tool, not as a fully integrated desktop app
store:

- **D-Bus/systemd files are inert metadata.** Flatpak installs its D-Bus
  service/interface XML, systemd user units and environment generators,
  triggers and tmpfiles snippets under `/usr/share`, `/usr/lib` and `/etc`,
  matching upstream packaging. Nothing starts a D-Bus daemon or systemd
  session automatically. Portal, session-helper and document services that
  rely on D-Bus activation will not be available until a user session bus
  is provided; basic local CLI operations (`flatpak --user install`,
  `list`, `info`, `run` of an app that does not require portals) can still
  be used.
- **No system helper / no setuid helper.** The Flatpak system helper is
  disabled, and `.prg` packages do not need privileged helpers. Prefer
  per-user installations (`flatpak --user ...`); system-wide operations
  still require root and do not get a systemd/polkit helper.
- **Unprivileged user namespaces are required for bwrap.** Bubblewrap is
  built without setuid. The kernel must allow unprivileged user namespaces
  (the Kelp kernel enables namespaces); otherwise `bwrap`/`flatpak run`
  will fail with a sandbox/namespace error. There is no udev rule or
  setuid fallback.
- **Live ISO rootfs needs the bwrap launcher.** The live ISO's `/` is the
  kernel initramfs `rootfs`, whose namespace root cannot be moved by
  `pivot_root(2)`; stock bubblewrap fails there with
  `bwrap: pivot_root: Invalid argument`. The `bubblewrap` package therefore
  installs the real binary as `/usr/libexec/bubblewrap/bwrap` and puts a small
  launcher at `/usr/bin/bwrap`. When `/` is `rootfs`, the launcher enters a
  private mount namespace, stacks a recursive bind mount of `/` on
  `/run/.bwrap-rootfs` (or a per-uid `/tmp/.bwrap-rootfs.UID` via an
  unprivileged user namespace), chroots into it and re-execs the real bwrap,
  so the usual pivot_root flow succeeds. Installed systems boot from a
  regular disk root and the launcher simply execs
  `/usr/libexec/bubblewrap/bwrap`.
- **fusermount3 is not setuid.** `fuse3` is installed without setuid root
  ownership. Some operations that need `revokefs-fuse` may fail if the
  kernel/user setup does not permit unprivileged FUSE mounts. There are no
  udev rules or init scripts.
- **No GNOME/GTK portal integration, dconf, malcontent or Wayland security
  context.** Apps that require desktops portals, dconf, parental controls,
  Wayland security-context or a systemd user session are not supported in
  the default session.
- **GPG signing needs a future `gnupg` package.** The library stack includes
  libgpg-error, libassuan and gpgme, but there is no `gpg`/`gnupg` binary
  package yet. Remote repositories and bundles that require OpenPGP
  signature verification may fail until `gnupg` is ported; use local,
  unsigned test remotes or wait for that follow-up. This does not affect
  local `.flatpak`/`.flatpakref` testing that does not verify signatures.
- **PNG-only icon support.** `gdk-pixbuf` in Kelp ships only the built-in
  PNG loader, so Flatpak's icon validator and app metadata should use PNG
  icons; SVG/JPEG/TIFF/GIF loaders are not available.
- **X11 and ALSA only.** Flatpak is configured with xauth support and the
  existing X11 stack, but there is no Wayland backend, D-Bus session bus,
  PulseAudio or PipeWire. Apps that require those facilities will not run
  correctly. The Flatpak profile hook is installed as
  `/etc/profile.d/flatpak.sh`, and Kelp's `/etc/profile` sources
  `/etc/profile.d/*.sh`, so starting a new login shell (or sourcing the file
  manually) adds flatpak export directories to `XDG_DATA_DIRS` for Kelp WM and
  rofi menus. Completions are installed under `/usr/share`; the Kelp WM session
  remains unchanged.

These limits are intentional for the minimal Kelp base: the Flatpak stack
is isolated behind `dive add flatpak` and never alters the default live ISO
or Kelp WM session.

## Testing

`scripts/flatpak-smoke.py --repo build/repo` boots the live ISO in QEMU,
serves the freshly built repository to the guest over QEMU user networking,
runs `dive sync` and `dive add flatpak`, and checks `dive list`,
`flatpak --version`, `bwrap --version`, `flatpak --user remotes`,
`flatpak --help` and a real bubblewrap sandbox. Without `--repo` the guest
uses dive's default published repository. CI runs the script from the `iso`
job as a non-blocking (`continue-on-error`) step so the live-ISO launcher and
the opt-in stack are exercised on every build.
