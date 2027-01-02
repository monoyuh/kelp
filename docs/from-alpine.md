# Switching from Alpine

Kelp keeps what makes Alpine attractive — small base, binary packages,
BusyBox-style minimalism, fast boot — and changes the two things that cause
friction for desktop and gaming use: the C library and the systems layer.

| | Alpine | Kelp |
| --- | --- | --- |
| libc | musl | glibc 2.44 (no musl, no compat layer) |
| Packages | `.apk` + `apk` (C) | `.prg` (zstd tar) + `dive` (Rust) |
| Repository | APKINDEX + `.apk` | `index.json` + one `.prg` per package |
| Init | OpenRC (shell scripts) | `kelp-init` (Rust PID 1, TOML services) |
| Shell/userland | BusyBox | BusyBox (same applets) |
| CPU baseline | x86-64 (often v2) | x86-64-v3 (Haswell: AVX2/FMA/BMI2) |
| `/` layout | merged `/usr` with `/bin` etc. symlinks | traditional FHS (`/bin`, `/sbin`, `/lib64`, `/usr`) |
| Build model | CI/builder builds binaries | CI builds everything from pinned sources; users download |

## Why glibc

Most proprietary Linux software is built against glibc. On musl that includes
Wine/Proton games (osu!stable, many Steam titles), closed-source tools and
some language runtimes. The typical workaround is a second libc plus a
container or namespace launcher (bubblewrap, Flatpak sandboxes, `proot`,
distrobox). That adds latency and moving parts. Kelp only ships glibc,
so ordinary glibc binaries run directly on the host.

The tradeoff is a slightly larger libc (~3 MB vs ~600 KB). That is noise next
to a desktop install, and the base root is still minimal: BusyBox, glibc, the
Rust tools, Limine, a kernel with Polaris firmware, `nano`/`ncurses` and
config files, with nothing extra running by default (the live ISO adds the
X11/IceWM desktop).

## Command map

| Alpine | Kelp |
| --- | --- |
| `apk add foo` | `dive add foo` |
| `apk del foo` | `dive del foo` |
| `apk upgrade` | `dive upgrade` |
| `apk search query` | `dive search query` |
| `apk info -a foo` | `dive info foo` |
| `apk info` | `dive list` |
| `apk info -L foo` (installed) | `dive files foo` |
| `apk update` | `dive sync` |
| `apk cache clean` | `dive clean` |
| `/etc/apk/repositories` | `/etc/dive/repos.conf` (or `--repo` / `$DIVE_REPO`) |
| `apk add --root /mnt ...` | `dive --root /mnt add ...` |

`dive` has no transaction database server and no lock files: installed state
is one JSON manifest per package in `/var/lib/dive/installed/`, written
atomically (`.part` + rename). A transaction downloads every archive before
unpacking any file, but skips checksum hashing: Kelp trades security checks
for install speed. `add`/`upgrade`/`del` journal touched files and manifests
under `/var/lib/dive/txn/` so an error rolls back immediately and a crash or
power loss is rolled back by the next `dive` command.

## Services

Alpine uses OpenRC init scripts under `/etc/init.d`. Kelp's PID 1 reads
`/etc/kelp/services.toml`:

```toml
[[service]]
name = "ttyS0"
exec = ["/sbin/getty", "-n", "-l", "/bin/sh", "115200", "ttyS0", "vt100"]
```

There is also a one-shot `/etc/kelp/rc` hook that runs before services
start (used for loopback and the console welcome). Services are respawned on
exit with backoff; `respawn = false` makes a service one-shot. `SIGUSR1`
halts, `SIGUSR2`/`SIGINT` (including Ctrl-Alt-Del) power off, and `SIGTERM`
reboots; each stops services and remounts `/` read-only before
the final reboot syscall.

## What is not here yet

Kelp 0.4.0 is a live base system with serial/console shell, `dive`, kernel,
binary repository and an experimental `kelp-install` disk installer with
root/user password setup plus the small X11 `kelp-install-gui` front end.
The single live ISO (and installed copy) includes the X11/IceWM desktop
with the KelpAurora theme, `underterm`, Mesa/GLX, AMDGPU Polaris firmware,
Intel and TP-Link Archer T3U Plus RTL8822BU Wi-Fi firmware with
`wpa_supplicant`/`libnl`; the `kelp-netd`/
`kelp-net` network manager handles hotplug DHCP on wired, USB-tethered and
wireless NICs (through `wpa_supplicant`), plus `kelp-perf` profiles,
`kelp-zram` and `kelp-bench`; `nano` is included and `ca-certificates` is
available from the repository along with opt-in Flatpak, `dmenu`/`rofi`
launchers, Firefox ESR, Doom, the audio stack (PulseAudio/PipeWire/WirePlumber/
pavucontrol) and tools (btop/afetch/hyfetch/cava/VSCodium) packages. The
base image remains ALSA-only; the audio stack is opt-in and started manually
(see [audio-stack.md](audio-stack.md) and [tools.md](tools.md)). Still
missing: Wi-Fi drivers beyond the bundled Intel and RTL8822BU adapters,
PipeWire/PulseAudio in the base image,
Wine, 32-bit multilib (64-bit Vulkan/RADV is included) and VA-API. See
[../ROADMAP.md](../ROADMAP.md); packages are added as recipes and built in CI
like the base ones.

## Differences in filesystem layout

`/bin`, `/sbin` and `/lib64` are real directories, not symlinks to `/usr`:

- glibc's loader and versioned libraries live in `/lib64`
- application libraries live in `/usr/lib`
- headers and other development files exist only in the build sysroot: `.prg`
  packages ship runtime files only and strip headers, static libraries and
  pkg-config files at pack time, so `/usr/include` is absent on target

Both `/lib64` and `/usr/lib` are compiled into the dynamic loader's search
path, so libraries installed either way are found.
