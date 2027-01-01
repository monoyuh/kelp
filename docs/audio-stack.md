# Audio stack (optional: PulseAudio, PipeWire, WirePlumber, pavucontrol)

`pulseaudio`, `pipewire`, `wireplumber` and `pavucontrol` are **opt-in**
packages. They are built and published in the binary repository, but they are
not installed by the live ISO or the default disk install: the live image and
`kelp-desktop` stay ALSA-only, with no systemd, udev or D-Bus daemon.

Install an audio server with `dive` and choose one stack:

```sh
dive sync
dive add pulseaudio
dive add pavucontrol                # PulseAudio + GTK3 mixer
# or
dive add pipewire wireplumber
dive add pavucontrol                # PipeWire + session manager
```

## What is built

| Package | Pin | Notes |
| --- | --- | --- |
| `pulseaudio` | 17.0 | sound server, `libpulse`, ALSA backend; no udev/systemd/BlueZ; ships `/etc/pulse/default.pa` |
| `pipewire` | 1.6.12 | daemon, `pipewire-pulse` compatibility server, SPA ALSA plugin and `libpipewire`; built with `-Dsession-managers=[]` |
| `wireplumber` | 0.5.21 | PipeWire session/policy manager with Lua 5.5 static lib; runtime config under `/usr/share/wireplumber` |
| `pavucontrol` | 5.0 | GTK3/gtkmm mixer; connects to a running PulseAudio server or the `pipewire-pulse` socket |
| `libsndfile` | 1.2.2 | audio file read/write library required by PulseAudio |
| `libltdl` | 2.6.2 | `libltdl` module loader from libtool, for PulseAudio's `module-ladspa-sink` |
| `lua` | 5.5.0 | Lua scripting library used by WirePlumber |
| `libsigcpp` | 2.12.1 | libsigc++ 2.x callbacks, gtkmm3 dependency chain |
| `glibmm` | 2.66.9 | glibmm/giomm 2.4 C++ bindings |
| `cairomm` | 1.12.0 | cairomm 1.0 C++ bindings for cairo |
| `pangomm` | 2.46.5 | pangomm 1.4 C++ bindings for Pango |
| `atkmm` | 2.28.5 | atkmm 1.6 C++ bindings for ATK |
| `gtkmm` | 3.24.10 | gtkmm 3.0 C++ bindings for GTK3 (pavucontrol) |

The builds are deliberately minimal:

- `pulseaudio` has udev, systemd, elogind, consolekit, BlueZ, GStreamer, JACK,
  X11 and the desktop extras disabled. It only talks to ALSA.
- There is no udev daemon, so `/etc/pulse/default.pa` loads an explicit
  `module-alsa-card device_id="0"` instead of `module-udev-detect`. Edit the
  card id there if the HDA/HDMI ordering differs on your machine.
- `pipewire` is built with `-Dsession-managers=[]` so no wireplumber
  subproject is downloaded; systemd/udev integration, video, JACK and
  Bluetooth are disabled. `wireplumber` uses the packaged Lua library.
- `pavucontrol` is built without libcanberra sound-theme support; its volume
  beep is a no-op.
- Both stacks install under `/usr`; configuration lives in `/etc/pulse` and
  `/usr/share/pipewire` + `/usr/share/wireplumber`.

## Usage

There are no services or autostart files, so start the server per user (for
example from a shell or an X session startup script):

```sh
# PulseAudio
pulseaudio --start
pavucontrol &                       # mixer, needs the server above

# PipeWire (start in this order, backgrounded)
pipewire &
wireplumber &
pipewire-pulse &                    # PulseAudio-compatible socket
pavucontrol &
```

`pavucontrol` and PulseAudio clients connect to the running PulseAudio server
or, under PipeWire, to the `pipewire-pulse` socket. `cava` (see
[tools.md](tools.md)) can read from ALSA, PulseAudio or PipeWire inputs.

## Caveats

- No Bluetooth audio and no udev hotplug; devices that appear after the server
  starts are not picked up automatically.
- Do not run PulseAudio and PipeWire's `pipewire-pulse` at the same time: both
  own the PulseAudio socket, so pick one stack.
- The default PulseAudio config assumes ALSA card 0; change `device_id` in
  `/etc/pulse/default.pa` if that is not the card you want.
- Neither stack is pulled in by `kelp-desktop`, required by the live image, or
  started at boot.
