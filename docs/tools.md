# Tools and visualizer (optional: btop, afetch, hyfetch, cava, VSCodium)

`btop`, `afetch`, `hyfetch`, `cava` and `vscodium` are **opt-in** packages.
They are built and published in the binary repository, but they are not
installed by the live ISO or the default disk install, and they do not change
the default Kelp WM session or `kelp-desktop` dependencies.

Install them with `dive` like any other optional package:

```sh
dive sync
dive add btop afetch hyfetch cava vscodium
```

## What is built

| Package | Pin | Notes |
| --- | --- | --- |
| `btop` | 1.4.8 | C++23 TUI resource monitor; GPU/ROCm probes disabled; themes and desktop entry included |
| `afetch` | 2.2.0 | small C99 system information fetch tool |
| `hyfetch` | 2.1.1 | Rust fetch tool with pride flags; embeds assets and uses packaged `fastfetch` as backend (no bash needed) |
| `cava` | 1.0.0 | console audio spectrum visualizer; ALSA, PulseAudio and PipeWire inputs; ncurses output |
| `vscodium` | 1.143.17232 | repackaged official prebuilt Electron tarball under `/usr/share/codium`, `/usr/bin/codium` symlink, desktop entry and icon |
| `fftw` | 3.3.10 | double-precision FFT library required by cava |
| `iniparser` | 4.3.2 | standalone INI parser required by cava |
| `libudev-zero` | 1.0.5 | `libudev.so.1` shim for udev-less systems (Electron/VSCodium runtime) |
| `libcups` | 2.4.21 | CUPS client library only; no print daemon, tools, PAM/D-Bus/Avahi |

The builds are deliberately minimal:

- `btop` is built without GPU/ROCm probes.
- `hyfetch` uses the packaged `fastfetch` backend because BusyBox/ash has no
  bash.
- `cava` uses the Kelp `ncurses`, ALSA, PulseAudio and PipeWire libraries;
  SDL/GLSL, JACK, PortAudio, sndio, OSS and coreaudio are disabled.
- `vscodium` keeps only the English (`en-US`) locale, ships the `codium`
  launcher and desktop entry, and links the `libudev-zero` shim and `libcups`
  client library. The bundled Microsoft authentication extension is removed
  because its MSAL binaries need WebKitGTK/Soup/Secret Service libraries that
  Kelp does not ship. It is a binary repack of the official tarball, not a
  source rebuild.

## Usage

```sh
btop                                # TUI resource monitor
afetch                              # quick system info
hyfetch                             # fetch tool with pride flags (fastfetch backend)
cava                                # console visualizer using its default input
```

`cava` supports ALSA, PulseAudio and PipeWire inputs. It reads the input from
its configuration (`~/.config/cava/config` or `/etc/cava/config`, input method
and source selected there); the matching audio server (see
[audio-stack.md](audio-stack.md)) must be running for the PulseAudio or
PipeWire inputs, while ALSA works on the base image.

VSCodium should be started inside an X11 session started with `kelp-startx`:

```sh
codium                              # or launch VSCodium from the desktop entry
codium --no-sandbox --user-data-dir=/tmp/codium   # when running as root
```

VSCodium caveats:

- Running Electron as root requires `--no-sandbox` and a writable
  `--user-data-dir` (for example `/tmp/codium`).
- The UI is English-only; non-English locale files are removed.
- The Microsoft authentication extension is not included, and the remote
  tunnel may not work because optional libraries are intentionally
  unpackaged.
- `libudev-zero` is only a `libudev.so.1` shim (no udev daemon), and
  `libcups` is only the client library (no printing stack).
- None of these packages are installed in the live image, pulled in by
  `kelp-desktop`, or required for the default session.
