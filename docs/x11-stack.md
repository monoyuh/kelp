# X11 desktop stack

The shipped desktop is a small X11 desktop: **IceWM**, **underterm** as the
default terminal, no display manager, no KDE/Qt, no Wayland requirement.
This note records the build order and package names used to assemble it.
The desktop chain is enabled in `ALL_PACKAGES` and baked into the live ISO via
`kelp-desktop`; `kelp-install` copies the live rootfs, so installed systems
also get the desktop. A bare root can still be assembled manually with
`dive --root ... add kelp-base kernel`.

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
| `xorgproto` | X11 protocol headers | autotools/meson | headers only, installs into `/usr/include/X11`; `--enable-legacy` keeps `XKBgeom.h` for libX11 and all protocol `.pc` files; build-only, packed from the full stage (not runtime-filtered) for build-time consumers |
| `xtrans` | X transport headers | autotools | header/script package needed by Xlib/xcb; build-only, packed from the full stage (not runtime-filtered) |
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
- **fonts**: `dejavu-fonts` (2.37, trimmed 8-file set — DejaVu Sans regular/bold/oblique/bold-oblique, Sans Mono regular/bold, Serif regular/bold — under `/usr/share/fonts/dejavu`).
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
  meson, no udev/tests/man pages, AMDGPU explicitly enabled for
  `libdrm_amdgpu`, Intel driver disabled without libpciaccess). `libelf`
  (elfutils 0.197 `libelf`-only build, needed by Mesa/radeonsi),
  `libxshmfence` (1.3.3) and `libXxf86vm` (1.1.7) complete the Mesa/DRI3/GLX
  dependencies. `libpciaccess` (0.19.1, meson, zlib/scanpci off) supplies
  `<pciaccess.h>` and PCI probing for Xorg and the fbdev driver. `libXfont2` (2.0.10, FreeType/builtin
  bitmap fonts, no bzip2/xfs). `libxcvt` (0.1.3, meson) and `openssl`
  (existing base package) provide CVT modelines and the SHA-1 backend for
  `xorg-server`.
- **input stack**: `libevdev` (1.14.0, meson, no tools/tests/docs), `mtdev`
  (1.1.7), `xf86-input-evdev` (2.11.0, libudev-free, installs
  `/usr/lib/xorg/modules/input/evdev_drv.so`).
- **X server and video**: `xorg-server` (26.1.0, meson-only, Xorg with
  modesetting + fbdevhw + libpciaccess probing, glamor over EGL/GBM, GLX DRI,
  DRI2/DRI3 (DRI1 off), no udev/systemd/legacy VGA/int10, Xvfb/Xnest/Xephyr
  disabled; DGA and Xv remain enabled because `xf86-video-fbdev` includes
  `dgaproc.h`/`xf86xv.h` and calls the server DGA helpers; installs
  `/usr/bin/Xorg`, the `/usr/bin/X` symlink,
  `/usr/lib/xorg/modules/drivers/modesetting_drv.so`,
  `libglamoregl.so`, `extensions/libglx.so` and `/var/lib/xkb`; the GLX
  AIGLX DRI driver search path is pinned to `/usr/lib/dri` rather than the
  cross-build dependency prefix recorded in `dri.pc`) and
  `xf86-video-fbdev` (0.5.1, `/dev/fb0` fallback).
- **session defaults**: `kelp-desktop` (overlay plus the small
  `/usr/bin/kelp-install-gui` binary, in `ALL_PACKAGES` and the live ISO):
  the **KelpAurora** flat deep-emerald IceWM theme (a colours-only theme in
  `/usr/share/icewm/themes/KelpAurora/default.theme` with no wallpaper or
  image decoder dependency; taskbar monitor applets off, Kelp menu and keys)
  and the optional graphical installer front end are installed for
  `/etc/skel` and `/root`. `kelp-install-gui` links only Xlib/Xft/fontconfig/
  freetype already in the live image, writes a temporary mode-0600 config and
  runs the same `/usr/bin/kelp-install` CLI. `/usr/bin/kelp-startx` generates evdev input sections
  from sysfs in a per-user writable config directory and passes it with
  `-configdir` (Xorg is built without udev, so the first pointer/keyboard are
  marked `CorePointer`/`CoreKeyboard` and all evdev sections get
  `AutoServerLayout`; this also works for non-root users). `/etc/kelp/rc`
  and the supervised `dev-perms` service run `/etc/kelp/dev-perms.sh` to keep
  `/dev/dri`, `/dev/fb0`, VT, evdev and ALSA nodes mode 0666 without udev,
  including devices that appear after boot, and the launcher selects
  `/usr/share/kelp/xorg-modesetting.conf`
  (explicit `Driver "modesetting"` + `kmsdev`, preferring an amdgpu-bound
  card and otherwise `card0`, in a per-session copy when the card is not
  card0) when a `/dev/dri/card*` node exists and the fbdev config otherwise
  (override with `KELP_XORG_CONFIG`), exports the underterm config when the
  user has none,
  and runs `/usr/bin/startx`; `/etc/X11/xinit/xinitrc` starts
  `icewm-session`, and IceWM's `startup` hook opens underterm running
  `fastfetch` then leaves an interactive shell in that window. The KelpAurora
  theme, prefs/menu/keys and a DejaVu Mono underterm config are installed for
  `/etc/skel` and `/root`; the taskbar CPU/memory/network/mailbox monitors
  are off by default so the idle desktop does not poll `/proc` on a timer.
  The base image's `kelp-perf`, `kelp-zram` and `kelp-bench` helpers are on
  the IceWM menu and Super+p/Super+z/Super+b; Super+i opens the installer.
  Naming the DRM node explicitly matters because this Xorg has neither udev
  nor PCI access to auto-discover a GPU. The installer copies the whole
  `/etc/skel` tree (including `.icewm` and `.config/underterm`) into a new
  user's home, so installed accounts start with the same desktop session
  defaults as root in the live image.

Optional launcher packages (`dmenu`, `rofi`, the xcb-util family,
`libxkbcommon` and `startup-notification`) are also built and published from
`ALL_PACKAGES`, but they are not installed by the live ISO, are not
dependencies of `kelp-desktop`, and do not alter the default IceWM session.
See [launchers.md](launchers.md).

Each recipe merges its dependencies' staged trees into a private prefix with
`stage_deps_prefix` and points pkg-config at that prefix through
`PKG_CONFIG_SYSROOT_DIR`, so host libraries are never picked up. CI installs
`pkg-config`, `ncurses-bin`, `ninja-build`, `perl`, `lzip`, `gyp`,
`libglib2.0-bin`, `libglib2.0-dev-bin`, `tcl` (SQLite 3.55's autosetup
configure needs `tclsh`) and pinned Meson 1.7.2 (from a Python venv; see
above) as build-time-only tools for these recipes. The
`iso` job also runs `scripts/desktop-smoke.py`, which boots the live image in
QEMU, starts `kelp-startx` on tty1 and checks that Xorg, IceWM and underterm
come up without fatal Xorg errors, plus `scripts/nonroot-x-smoke.py`, which
creates a uid 1000 user, starts `kelp-startx` on tty2 through a fresh
session/controlling tty, and verifies the X server runs as that user and
writes its log under `~/.local/state/xorg/Xorg.0.log`.

## Layer 2 — graphics/font foundations

| Package | Build system | Notes |
| --- | --- | --- |
| `zlib` | autotools/configure | common compression dependency; needed by the X11/Mesa and Firefox stacks |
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
| `libdrm` | meson | needed by modesetting driver and Mesa; AMDGPU enabled (`libdrm_amdgpu`) |
| `libelf` | autotools | elfutils 0.197 targeted `libelf`-only build for Mesa/radeonsi |
| `libxshmfence`, `libXxf86vm` | autotools | Mesa DRI3/GLX loader dependencies |
| `vulkan-headers` | cmake | Vulkan SDK 1.4.370.0 headers; build-only, packed from the full stage (not runtime-filtered) for build-time consumers |
| `vulkan-loader` | cmake | Khronos loader `libvulkan.so.1` with X11/XCB WSI (no Wayland); discovers ICDs in `/usr/share/vulkan/icd.d` |
| `mesa` | meson | 26.3.3; radeonsi (ACO, no LLVM) + RADV (ACO-only Vulkan) + softpipe, X11 GLX/EGL/GBM, zstd shader cache (4 GiB default cap), no libglvnd |
| `xorg-server` | autotools/meson | modesetting + evdev/kbd drivers + glamor + GLX DRI + DRI2/DRI3, no udev; installs `/usr/bin/Xorg`; symlink/launcher provides `X` |
| `xinit`/`startx` | autotools | `startx` helper; the supported session entry point is `kelp-startx` |

Xorg needs `/var/lib/xkb` or `/tmp` writable for compiled keymaps. The
kernel enables QEMU's bochs and virtio-gpu DRM drivers plus simpledrm, so the
QEMU smoke test can exercise the modesetting driver with `-vga std`. Xorg is
built with libpciaccess enabled (`pciaccess` staged before `xorg-server`) and
without udev.

## AMD GPU stack (AMDGPU + Polaris firmware + Mesa)

The kernel builds **`amdgpu` as a module** (`CONFIG_DRM_AMDGPU=m`,
`CONFIG_DRM_AMD_DC=y`, `CONFIG_FW_LOADER=y`), while `CONFIG_DRM_I915` and
`CONFIG_DRM_NOUVEAU` stay disabled. Built-in probing would run before the
root filesystem and `/lib/firmware/amdgpu` are available on installed systems
that have no initramfs, so `/etc/kelp/rc` launches
`/etc/kelp/hw-probe.sh` in the background. It detects an AMD PCI display
device (`vendor 0x1002`, class `0x03*`), runs `modprobe amdgpu`, waits up to
15 seconds for the amdgpu-bound `/dev/dri/card*` node (which may not be card0
when simpledrm or bochs already owns card0), chmods
DRM/render/VT/input/ALSA/fbdev nodes, and writes `/run/kelp-hw-probe.done`;
every step is best-effort and never blocks boot. `kelp-startx` waits briefly
(up to 10 s) for amdgpu or the done marker before choosing a DRM card.

`linux-firmware-amdgpu` pins the 62 Polaris 10/11/12 blobs from linux-firmware
tag `20261224` at commit `943d364590d7e386d99efb75146b21bb4b91beaa` (verified
against `files.sha256`) into `/lib/firmware/amdgpu`. It is wired into the `kernel` and `kelp-base`
package dependencies so both the live root and installed disks include it.

`mesa` 26.3.3 is built without libglvnd (`-Dglvnd=disabled`) and without LLVM
(`-Dllvm=disabled`, `-Damd-use-llvm=disabled`). It installs its own
`libGL.so.1`, `libEGL.so.1`, `libgbm.so.1`, `libgallium-26.3.3.so`, the
`libdril_dri.so` DRI megadriver and the
`radeonsi_dri.so`/`swrast_dri.so`/`kms_swrast_dri.so` symlinks (using ACO for
radeonsi and softpipe as the no-LLVM software fallback), plus
`/usr/lib/gbm/dri_gbm.so` and `gl`/`glx`/`egl`/`gbm`/`dri` pkg-config files.

64-bit Vulkan comes from two packages on the same X11 dependency base:

- `vulkan-headers` (Vulkan SDK 1.4.370.0) is a header-only build dependency
  with the `VulkanHeaders` CMake package (the registry data is dropped because
  the loader builds its checked-in generated sources). It is never installed
  in the live rootfs.
- `vulkan-loader` builds `libvulkan.so.1` / `libvulkan.so.1.4.370` with XCB
  and Xlib WSI enabled (Wayland, DirectFB and Xlib-Xrandr acquisition off).
  The loader searches `/usr/share/vulkan/icd.d`, `/etc/vulkan/icd.d` and
  `/usr/local/share/vulkan/icd.d` for ICD manifests.
- `mesa` adds `-Dvulkan-drivers=amd` with ACO only (RADV does not need LLVM
  when `amd-use-llvm=disabled`; Mesa bundles the Vulkan headers it compiles
  against). It installs `/usr/lib/libvulkan_radeon.so` and
  `/usr/share/vulkan/icd.d/radeon_icd.x86_64.json`, whose `library_path` is
  `/usr/lib/libvulkan_radeon.so`. `-Dzstd=enabled` switches the on-disk
  shader cache from zlib to zstd, and `-Dshader-cache-max-size=4G` raises the
  default cap from 1 GiB (a cap, not a preallocation; `MESA_SHADER_CACHE_MAX_SIZE`
  still overrides it per process). RADV's `RADV_PERFTEST` switches stay at
  their defaults; Mesa's own `01-radv-performance.conf` drirc ships per-game
  tuning, and users can opt into e.g. `RADV_PERFTEST=nircache` manually.

`libdrm` builds `libdrm_amdgpu.so.1`, and `libepoxy` and `xorg-server` enable
EGL/GLX/glamor/DRI. `glxcheck` (a tiny local GLX client, pulled in by
`kelp-desktop`) opens a GLX context, prints renderer/version and clears a
small window so the QEMU smoke tests and real-hardware checks can verify
rendering rather than only Xorg's log. `scripts/build-iso.sh` asserts that
the live rootfs contains `libvulkan.so.1`, `libvulkan_radeon.so` and the RADV
ICD manifest, and that the build-only `vulkan-headers` package never leaked
in. 32-bit Vulkan/RADV and VA-API are not part of this 64-bit stack.

CI's Meson venv includes `mako`, `PyYAML` and `packaging` for Mesa's
build scripts. Hardware GPU drivers beyond `amdgpu` remain deferred.

## Layer 4 — terminal, window manager, utilities

| Package | Depends | Notes |
| --- | --- | --- |
| `underterm` | `libX11 libXext libXft libXrender libxcb imlib2 zlib fontconfig freetype harfbuzz` | Recipe already staged at `packages/underterm/` (pinned v1.8.0, X11-only). Builds `underterm-x11`, installs `underterm` symlink, terminfo (`underterm`, `underterm-256color`), desktop entry and config. Enabled in `ALL_PACKAGES` in dependency order. |
| `icewm` | X11 client libs + `libXft`/`fontconfig`/`freetype` | C++ build; needs `gcc-runtime` (`libstdc++`). Ships only the fallback `default` theme (upstream's other colour themes are trimmed); KelpAurora, menu and `/etc/skel/.icewm` prefs come from `kelp-desktop`. |
| `xterm` | X11 + Xft/fontconfig | Optional fallback terminal; no need to ship by default if underterm works. |
| clipboard/screenshot tools | X11 | Add small `xclip`/`xsel` and `scrot`/`maim` equivalents only when needed |

`icewm` and `underterm` work with the software fallback (softpipe) and with
the AMDGPU/radeonsi stack above. Intel (`i915`) and NVIDIA (`nouveau`) GPU
drivers and hardware video acceleration (VA-API) are still deferred (64-bit
RADV Vulkan is provided by the Mesa stack above; 32-bit Vulkan is part of the
separate multilib work).

## Implementation milestones

1. Built and enabled `xorgproto` through `libxcb`/`libX11` and the
   `freetype`/`fontconfig`/`libXft` chain.
2. Built and enabled `libxcvt`, `libevdev`, `mtdev`, `xorg-server` 26.1 and
   `xf86-input-evdev`/`xf86-video-fbdev`, and added a QEMU desktop smoke boot.
   `xorg-server` needs `openssl` staged before it for `-Dsha1=libcrypto`,
   `libpciaccess` for `xf86Pci.h`/modesetting/fbdev, and
   `libxcvt`/`libdrm`/`pixman`/`libXfont2`/`libxkbfile`/`xkbcomp`/
   `xkeyboard-config` all precede it.
3. Enabled `underterm` and `icewm`, added `kelp-startx` (bare `startx` skips
   the generated evdev input config and breaks input without udev), and
   installed default IceWM/underterm configuration for `/etc/skel` and
   `/root`.

The desktop can be reinstalled on a running system with `dive add kelp-desktop`.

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
