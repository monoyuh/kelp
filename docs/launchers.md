# Desktop launchers (optional: dmenu and rofi)

`dmenu` and `rofi` are **opt-in** desktop launcher packages. They are built
and published in the binary repository, but they are not installed by the
live ISO or the default disk install, and they do not change the default
Kelp WM session, menus or `kelp-desktop` dependencies.

Install them with `dive` like any other optional package:

```sh
dive sync
dive add dmenu
dive add rofi
```

## What is built

The table lists recipe outputs; plugin headers and pkg-config metadata noted
below are build-time only and are stripped from the shipped `.prg` (see
[packaging.md](packaging.md)).

| Package | Pin | Notes |
| --- | --- | --- |
| `dmenu` | 5.4 | `dmenu`, `dmenu_path`, `dmenu_run`, `stest` and man pages; scripts use `/bin/sh` |
| `rofi` | 2.1.2 | X11/XCB-only `rofi`, plugin headers, pkg-config metadata, themes, icon, desktop entry, man pages and `rofi-sensible-terminal` |
| `libxkbcommon` | 1.13.3 | core `libxkbcommon` and `libxkbcommon-x11`; XKB data root pinned to `/usr/share/X11/xkb` |
| `xcb-util` | 0.4.1 | `libxcb-util` and `xcb-util`/`xcb-atom`/`xcb-aux`/`xcb-event` metadata |
| `xcb-util-wm` | 0.4.2 | `libxcb-ewmh` and `libxcb-icccm` |
| `xcb-util-keysyms` | 0.4.1 | `libxcb-keysyms` |
| `xcb-util-renderutil` | 0.3.10 | `libxcb-render-util` |
| `xcb-util-image` | 0.4.1 | `libxcb-image` |
| `xcb-util-cursor` | 0.1.6 | `libxcb-cursor` |
| `startup-notification` | 0.12 | `libstartup-notification-1` (`libsn`) |

`rofi` requires `cairo>=1.18.6-1`: the rebuilt cairo enables the XCB and
XCB-shm backends (`cairo-xcb.pc`, `cairo-xcb.h`) while keeping the existing
Xlib backend for GTK3. `dmenu` uses the existing `libX11`, `libXinerama`,
`libXft`, `libfontconfig` and `libfreetype` packages.

The builds are deliberately minimal:

- `rofi` is configured with `-Dwayland=disabled -Dxcb=enabled -Dimdkit=false
  -Dcheck=disabled`. The existing GLib, Pango, GdkPixbuf, cairo and X11/XCB
  packages supply its dependencies; no Wayland, libcheck or separate GLib is
  built.
- `rofi-theme-selector` is not shipped. Upstream's script relies on bash
  arrays and `[[`, and Kelp has no bash. The `rofi` binary and other modes
  are unaffected.
- `rofi-sensible-terminal` is patched to `#!/bin/sh` and adds `underterm` to
  its terminal search list, so terminal-launched applications and
  `rofi -show run`'s terminal handling find Kelp's default terminal.
- `rofi.desktop` uses `Exec=rofi -show drun`; upstream's bare `rofi -show`
  lacks a mode argument.
- Host build tools only: the XCB recipes need `m4` (`xcb-util-wm`) and
  `gperf` (`xcb-util-cursor`); rofi needs `flex`, `bison` and
  `glib-compile-resources`. These are CI build-time tools, not shipped.

## Usage

Run these inside an X11 session started with `kelp-startx` (bare `startx`
lacks Kelp's generated evdev input configuration):

```sh
dmenu_run                    # PATH command launcher with history cache
printf 'underterm\nrofi -show run\n' | dmenu -l 10
rofi -show drun              # installed .desktop applications
rofi -show run               # PATH commands
rofi -show window            # open windows
```

If you want key bindings, add them to your own `~/.icewm/keys` (for example
`key "Alt+F2" dmenu_run` and `key "Super+d" rofi -show drun`); the shipped
Kelp WM defaults and menu are left unchanged. None of these packages are
installed in the live image, pulled in by `kelp-desktop`, or required for
the default session.
