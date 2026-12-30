# 0.6 X11 desktop stack plan

The 0.6 target is a small X11 desktop: **IceWM**, **underterm** as the
default terminal, no display manager, no KDE/Qt, no Wayland requirement.
This note records the build order and package names so the recipes can be
added without guessing dependencies. The 0.6 desktop chain is staged in
`ALL_PACKAGES` for the desktop test ISO; the base install still only pulls
`kelp-base` and `kernel` (the live image adds `fastfetch` and `kelp-desktop`,
which pulls the X11/IceWM/underterm stack).

## Build-time helpers (CI only, not shipped)

Besides the existing cross toolchain, CI needs `pkg-config` and (for meson
projects) `meson` + `ninja-build` with host `python3`. Because GLib 2.90
and gdk-pixbuf 2.44 require Meson >= 1.5 while Ubuntu 24.04 ships 1.3.x,
CI installs a pinned Meson 1.7.2 into a throwaway Python venv ahead of the
system `meson`. These run on the runner only; they are never installed in
the Kelp root filesystem.

## Layer 1 — headers, protocol and base libraries

Add recipes and entries in this order (dependency order matters because
later recipes link against earlier `$WORK/stage/<pkg>` trees):

| Package | Upstream role | Build system | Notes |
| --- | --- | --- | --- |
| `xorgproto` | X11 protocol headers | autotools/meson | headers only, installs into `/usr/include/X11`; `--enable-legacy` keeps `XKBgeom.h` for libX11 and all protocol `.pc` files |
| `xtrans` | X transport headers | autotools | header/script package needed by Xlib/xcb |
| `libXau` | X authorization | autotools | needed by libxcb/libX11 |
| `libXdmcp` | display manager control protocol | autotools | needed by libxcb/libX11 |
| `xcbproto` | XML protocol descriptions | autotools/meson | installs `/usr/share/xcb`; libxcb build uses it |
| `libxcb` | X protocol C binding | autotools | needs Python during build for protocol codegen; build `libxcb-shm`, `libxcb-xkb` etc. |
| `libX11` | Xlib + `libX11-xcb` | autotools | core client library; produces `libX11-xcb.so` too |
| `libXext` | X11 extensions | autotools | XShm/XShape etc. |
| `libXrender` | Xrender | autotools | needs `libX11` |
| `libXfixes`, `libXdamage`, `libXcomposite`, `libXrandr`, `libXinerama`, `libXcursor`, `libXRes`, `libXi`, `libICE`, `libSM` | small X11 client libraries | autotools | split recipes; add as needed by Xorg/IceWM; `libXcursor`/`libXrandr` need `libXrender`/`libXfixes` |
| `libXpm` | XPM images | autotools | needs Xlib/Xext; useful for IceWM icons/theme |
| `libfontenc`, `libXfont2`, `libxkbfile` | Xorg font/keymap support | autotools | needed by xorg-server |

Staged with pinned checksums under `packages/` and enabled in
`ALL_PACKAGES` in dependency order for the desktop test ISO:

- **headers/compression/XML**: `xorgproto` (2026.1), `xtrans` (1.6.0),
  `libXau` (1.0.12), `libXdmcp` (1.1.5), `zlib` (1.4), `expat` (2.11.0).
- **XCB**: `xcb-proto` (1.17.0), `libxcb` (1.17.0).
- **fonts/images**: `libpng` (1.6.59), `freetype` (2.15.0), `fontconfig`
  (2.16.0), `harfbuzz` (15.2.0, meson, core + `hb-ft` + `hb-gobject` for
  Pango; GLib/GObject enabled, ICU/Cairo/graphite off), `imlib2`
  (1.13.0, X11 + PNG/zlib/FreeType only).
- **X client libraries**: `libX11` (1.8.14), `libXext` (1.3.7),
  `libXrender` (0.9.13), `libXfixes` (6.0.2), `libXcursor` (1.2.3),
  `libXrandr` (1.5.5), `libXinerama` (1.1.6), `libXcomposite` (0.4.7),
  `libXdamage` (1.1.7), `libXi` (1.8.4), `libICE` (1.1.2), `libSM` (1.2.6),
  `libXpm` (3.5.20), `libXft` (2.3.9), `libfontenc` (1.1.10).
- **fonts**: `dejavu-fonts` (2.37, TTF under `/usr/share/fonts/dejavu`).
- **X apps/data**: `libXt` (1.3.1), `libXmu` (1.3.1, `libXmu` + `libXmuu`),
  `xkeyboard-config` (2.48, meson, `/usr/share/X11/xkb` symlink),
  `libxkbfile` (1.2.0, meson), `xkbcomp` (1.5.0), `xauth` (1.1.5),
  `xinit` (1.4.4, `startx` configured with underterm as default terminal and
  `/usr/bin/X` as server).
- **window manager**: `icewm` (4.2.0, C++/gcc-runtime, XFT/Xinerama/Xrandr,
  imlib2 + XPM image backend, `--with-xterm=underterm`, no sound/i18n/FDO
  menus/rsvg yet). The `.tar.lz` release is unpacked with `lzip` (CI build
  dependency).
- **Xorg foundations**: `pixman` (0.46.4, meson) and `libdrm` (2.4.134,
  meson, no udev/tests/man pages, Intel driver disabled without
  libpciaccess). `libpciaccess` (0.19.1, meson, zlib/scanpci off) supplies
  `<pciaccess.h>` and PCI probing for Xorg and the fbdev driver. `libXfont2` (2.0.10, FreeType/builtin
  bitmap fonts, no bzip2/xfs). `libxcvt` (0.1.3, meson) and `openssl`
  (existing base package) provide CVT modelines and the SHA-1 backend for
  `xorg-server`.
- **input stack**: `libevdev` (1.14.0, meson, no tools/tests/docs), `mtdev`
  (1.1.7), `xf86-input-evdev` (2.11.0, libudev-free, installs
  `/usr/lib/xorg/modules/input/evdev_drv.so`).
- **X server and video**: `xorg-server` (26.1.0, meson-only, Xorg with
  modesetting + fbdevhw + libpciaccess probing, no GLX/glamor/DRI1-3/
  udev/systemd/legacy VGA/int10, Xvfb/Xnest/Xephyr disabled; DGA and Xv
  remain enabled because `xf86-video-fbdev` includes `dgaproc.h`/`xf86xv.h`
  and calls the server DGA helpers; installs `/usr/bin/Xorg`,
  the `/usr/bin/X` symlink, `/usr/lib/xorg/modules/drivers/modesetting_drv.so`
  and `/var/lib/xkb`) and `xf86-video-fbdev` (0.5.1, `/dev/fb0` fallback).
- **session defaults**: `kelp-desktop` (file-only overlay, in `ALL_PACKAGES`
  and the live ISO): `/usr/bin/kelp-startx` generates evdev input sections
  from sysfs in a per-user writable config directory and passes it with
  `-configdir` (Xorg is built without udev, so the first pointer/keyboard are
  marked `CorePointer`/`CoreKeyboard` and all evdev sections get
  `AutoServerLayout`; this also works for non-root users), selects
  `/usr/share/kelp/xorg-modesetting.conf`
  (explicit `Driver "modesetting"` + `kmsdev /dev/dri/card0`) when
  `/dev/dri/card0` exists and the fbdev config otherwise (override with
  `KELP_XORG_CONFIG`), exports the underterm config when the user has none,
  and runs `/usr/bin/startx`; `/etc/X11/xinit/xinitrc` starts
  `icewm-session`, and IceWM's `startup` hook opens underterm running
  `fastfetch` then leaves an interactive shell in that window. IceWM
  prefs/menu and a DejaVu Mono underterm config are installed for
  `/etc/skel` and `/root`; the taskbar CPU/memory/network/mailbox monitors
  are off by default so the idle desktop does not poll `/proc` on a timer.
  Naming the DRM node explicitly matters because this Xorg has neither udev
  nor PCI access to auto-discover a GPU.

Each recipe merges its dependencies' staged trees into a private prefix with
`stage_deps_prefix` and points pkg-config at that prefix through
`PKG_CONFIG_SYSROOT_DIR`, so host libraries are never picked up. CI installs
`pkg-config`, `ncurses-bin`, `ninja-build`, `perl`, `lzip`, `gyp`,
`libglib2.0-bin`, `libglib2.0-dev-bin`, `tcl` (SQLite 3.55's autosetup
configure needs `tclsh`) and pinned Meson 1.7.2 (from a Python venv; see
above) as build-time-only tools for these recipes. The
`iso` job also runs `scripts/desktop-smoke.py`, which boots the live image in
QEMU, starts `kelp-startx` on tty1 and checks that Xorg, IceWM and underterm
come up without fatal Xorg errors.

## Layer 2 — graphics/font foundations

| Package | Build system | Notes |
| --- | --- | --- |
| `zlib` | autotools/configure | common compression dependency; already needed by future IMG/browser stack |
| `libpng` | autotools/CMake | zlib |
| `expat` | autotools/CMake | fontconfig XML parser |
| `freetype` | autotools/meson | zlib + libpng; disable optional brotli/bzip2 unless needed |
| `libXft` | autotools | needs `libX11`, `libXrender`, `freetype`, `fontconfig` |
| `fontconfig` | autotools/meson | needs `freetype`, `expat`; installs config to `/etc/fonts` |
| `harfbuzz` | meson | needs `freetype`; GLib/GObject enabled for `hb-gobject`/Pango, ICU/Cairo/graphite off |
| `pixman` | meson | CPU rasterizer; needed by Xorg/Cairo |
| `imlib2` | autotools | needs `freetype`, `fontconfig`, `libpng`, zlib; disable optional JPEG/GIF/TIFF if not needed |

Fonts: package a small default family (DejaVu Sans Mono + DejaVu Sans,
plus Iosevka or Liberation Mono if size allows) and a `fontconfig` cache
generation hook/startup step. `underterm` uses fontconfig names such as
`DejaVu Sans Mono:pixelsize=14`.

## Layer 3 — input, keyboard and the X server

| Package | Build system | Notes |
| --- | --- | --- |
| `xkeyboard-config` | autotools/meson | runtime XKB data under `/usr/share/X11/xkb` |
| `libxkbcommon` | meson | needs `xkeyboard-config` at runtime; optional X11 support needs `libX11`/`libxcb` |
| `libevdev` | meson | input event library |
| `libinput` | meson | needs `libevdev`; if no udev in Kelp, build without libudev and use evdev driver directly for Xorg |
| `xkbcomp` | autotools | compiles keymaps; `libxkbfile` + `libX11` |
| `libdrm` | meson | needed by modesetting driver; also future Mesa |
| `xorg-server` | autotools/meson | build only modesetting + evdev + kbd drivers, no GLX/glamor/DRI/udev initially; installs `/usr/bin/Xorg`; symlink/launcher provides `X` |
| `xinit`/`startx` | autotools | `startx` helper or tiny Rust launcher in Kelp 0.6 |

Xorg needs `/var/lib/xkb` or `/tmp` writable for compiled keymaps. The
kernel enables QEMU's bochs and virtio-gpu DRM drivers plus simpledrm, so the
QEMU smoke test can exercise the modesetting driver with `-vga std`; real GPU
drivers and Mesa are still deferred. Xorg is built with libpciaccess enabled
(`pciaccess` staged before `xorg-server`) and without udev.

## Layer 4 — terminal, window manager, utilities

| Package | Depends | Notes |
| --- | --- | --- |
| `underterm` | `libX11 libXext libXft libXrender libxcb imlib2 zlib fontconfig freetype harfbuzz` | Recipe already staged at `packages/underterm/` (pinned v1.8.0, X11-only). Builds `underterm-x11`, installs `underterm` symlink, terminfo (`underterm`, `underterm-256color`), desktop entry and config. Enabled in `ALL_PACKAGES` in dependency order. |
| `icewm` | X11 client libs + `libXft`/`fontconfig`/`freetype` | C++ build; needs `gcc-runtime` (`libstdc++`). Ship a small default theme, menu and `/etc/skel/.icewm` prefs. |
| `xterm` | X11 + Xft/fontconfig | Optional fallback terminal; no need to ship by default if underterm works. |
| clipboard/screenshot tools | X11 | Add small `xclip`/`xsel` and `scrot`/`maim` equivalents only when needed |

`icewm` and `underterm` can be tested without Mesa once Xorg modesetting
works on QEMU/framebuffer; hardware GPU drivers (`i915`, `amdgpu`,
`nouveau`) and Mesa become mandatory for real desktops/gaming in 0.6/0.7.
When enabling GPU drivers, re-enable the kernel options explicitly disabled
in the `gen-config` option set (`gen-config/src/lib.rs`) and split firmware into vendor packages.

## Suggested first CI milestone

1. Build and package `xorgproto` through `libxcb`/`libX11` and a minimal
   `freetype`/`fontconfig`/`libXft` chain.
2. Build `libxcvt`, `libevdev`, `mtdev`, `xorg-server` 26.1 and
   `xf86-input-evdev`/`xf86-video-fbdev`, then run a QEMU smoke boot.
   Note that `xorg-server` needs `openssl` staged before it for
   `-Dsha1=libcrypto`, `libpciaccess` for `xf86Pci.h`/modesetting/fbdev, and
   `libxcvt`/`libdrm`/`pixman`/`libXfont2`/`libxkbfile`/`xkbcomp`/
   `xkeyboard-config` all precede it.
3. Enable `underterm` and `icewm`, test `startx` from the tty in QEMU, then
   add the 0.6 session launcher and default `~/.icewm` configuration.

The whole 0.6 chain is now enabled in `ALL_PACKAGES` (CI validates it) and
`kelp-desktop` is baked into the live ISO; the installed base remains the
minimal `kelp-base` + `kernel` set, with desktop packages installed via `dive`.

## Optional: Doom on the base console

`doomgeneric` (upstream commit `e257a095`, Linux VT backend) and `freedoom`
(Phase 1 + Phase 2 WADs) are optional packages, not part of the live ISO.
The VT backend writes straight to `/dev/fb0`, reads keyboards from
`/dev/input/event*` and needs no X11/SDL/audio server, so it runs on the
minimal 0.3 base console. After `dive sync && dive add doomgeneric freedoom`,
run `doom` (wrapper) or `doomgeneric -iwad /usr/share/doom/freedoom1.wad`;
`freedoom2.wad` is the Doom II-compatible IWAD. On X11 desktops the same
`doom` command takes over the current VT, so run it from a switchable console
or wait for a windowed SDL/X11 port package.
