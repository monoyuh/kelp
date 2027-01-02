# Firefox dependency stack

Firefox ESR is the large optional desktop application. It is **not** part of
the default base install or the live ISO; the Firefox workflow publishes it
to `pkg-repo` as an opt-in package. Kelp stays glibc-only and
source-built: no distro browsers, no bundled Rust/Cargo downloads, and no
default PipeWire/Flatpak/D-Bus daemon requirement. The D-Bus library and
daemon are built only so ATK/GTK3 can link; the default IceWM/underterm
session does not start a bus.

## Dependency recipes

The library stack is enabled in `ALL_PACKAGES` in dependency order, ahead of
the X11 server and `kelp-desktop`. `firefox` itself stays out of
`ALL_PACKAGES` and is built by the separate Firefox workflow.

| Package | Pin | Recipe notes |
| --- | --- | --- |
| `pcre2` | 10.50 | autotools; 8-bit library only, JIT enabled; `libpcre2-8.pc` + `pcre2.h` |
| `libffi` | 3.8.3 | autotools; shared `libffi.so.8`, docs off, static archive removed |
| `sqlite` | 3.55.0 | autotools; shared `libsqlite3.so.0`, threadsafe, FTS3/4/5 + RTREE + JSON + math/session (`--all`), no readline |
| `glib` | 2.90.3 | meson; GLib/GObject/GIO/GModule shared libs; pcre2 + libffi + zlib; introspection, NLS, libmount, SELinux, xattr, libelf, sysprof, docs and tests off |
| `dbus` | 1.16.6 | meson; libdbus-1 + dbus-daemon; systemd, SELinux, AppArmor, libaudit, X11 autolaunch, docs, tools and tests off; no bus is started by default |
| `harfbuzz` | 15.2.0 | meson; FreeType and GObject shims enabled (`hb-ft`, `hb-gobject`); Pango needs `harfbuzz-gobject >= 4.3`; ICU/Cairo/graphite/introspection off |
| `gdk-pixbuf` | 2.44.8 | meson; PNG loader only (`builtin_loaders=png`), JPEG/TIFF/GIF/others/thumbnailer off; GLib + libpng |
| `cairo` | 1.18.6-1 | meson; PNG/zlib/FreeType/Fontconfig/Xlib-Xrender + cairo-gobject; xcb enabled and xlib-xcb disabled (for `rofi`); tee, spectre, symbol lookup, tests and docs off |
| `fribidi` | 1.0.18 | meson; libfribidi.so.0 only, docs/tests/CLI off; hard Pango dependency |
| `pango` | 1.56.4 | meson; Pango/PangoCairo/PangoFT2 with GLib, Cairo, FreeType, Fontconfig, HarfBuzz and FriBidi; introspection/docs/tests/examples/libthai/sysprof/xft off |
| `libxml2` | 2.15.4 | meson; libxml2.so.16 + tools; docs/Python/ICU/readline/debug shell off; needed by at-spi2-core |
| `libXtst` | 1.2.6 | autotools; XTEST/RECORD client library; specs/docs off; needed by at-spi2-core X11 bridge |
| `at-spi2-core` | 2.62.2 | meson; full ATK + atspi + atk-bridge (GTK3 X11 hard-requires atk-bridge-2.0); stages `dbus-1`; systemd/SELinux/introspection/docs/gtk2 module off; dbus-daemon path `/usr/bin/dbus-daemon` |
| `libepoxy` | 1.5.10 | meson; X11 + GLX + EGL headers/dispatch on against staged Mesa/EGL (GTK3 and Xorg glamor need them); libGL/libEGL are dlopened at runtime; docs/tests off |
| `gtk3` | 3.24.43 | meson; X11 backend only, builtin XIM immodule; Wayland/Broadway/Windows/Quartz, CUPS/colord, tracker, introspection, docs, demos/examples/tests off |
| `nspr` | 4.41 | out-of-tree autotools cross build; host gcc builds nsinstall, target builds libnspr4/libplc4/libplds4; IPv6/pthreads, debug off |
| `nss` | 3.135 | NSS gyp+ninja build with `--opt --disable-tests --system-sqlite`, system NSPR from staged prefix, `-Dsign_libs=0` (no target shlibsign run on host) and `-Ddisable_werror=1` for GCC 16; needs host `gyp` in CI; installs libnss3/libssl3/libsmime3/libnssutil3/libsoftokn3/libfreebl3/libfreeblpriv3/libnssckbi + tools (removing the non-ELF `*.so.TOC` side files), public headers including `mozpkix/`, and nss.pc (headers and pkg-config files stay build-time and are filtered from the `.prg`) |
| `alsa-lib` | 1.2.16.1 | autotools; libasound + ALSA plugins/config; Python, resmgr, static archives off; ALSA-only default audio (no PulseAudio/PipeWire) |

Host build tools needed by this stack in CI: pinned Meson 1.7.2 (GLib
2.90 and gdk-pixbuf 2.44 require Meson >= 1.5; the runner's apt package is
too old), `ninja`, `cmake`, `gperf`, `gettext`, `gyp`, `pkg-config`, `tcl`
(for SQLite 3.55's autosetup configure), and GLib's host code generators
(`libglib2.0-bin` provides `glib-compile-schemas`; `libglib2.0-dev-bin`
provides `glib-mkenums`, `glib-genmarshal`, `glib-compile-resources`,
`gdbus-codegen`). Target libraries always come from the staged prefixes,
never from host `/usr`.

The X11 stack supplies the graphics/font base Firefox links against:
`glibc zlib libpng freetype fontconfig expat openssl harfbuzz pixman libdrm`
`libelf libxshmfence libXxf86vm mesa` (Mesa 26.3.3 with radeonsi/ACO,
64-bit RADV/ACO Vulkan and softpipe, X11 GLX/EGL/GBM, no libglvnd; AMDGPU
kernel module + Polaris firmware from `linux-firmware-amdgpu` loaded in the
background by `/etc/kelp/hw-probe.sh`, launched from `/etc/kelp/rc`)
`xorgproto xtrans libXau libXdmcp xcb-proto libxcb libX11 libXext libXrender`
`libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi`
`libICE libSM libXpm libXft libfontenc libXt libXmu libxkbfile`
`dejavu-fonts`.

## Firefox package (separate workflow)

`packages/firefox/build.sh` pins Firefox ESR `153.9.0esr`
(`ddfc6ee6a3c1ee1af70630a09e1273325dfaec3de3ee42dd56e0c5397b04fd56`) and
builds it with the Kelp cross toolchain, the release tarball's vendored Rust
crates and a bundled ICU/media stack. The mozconfig selects the X11-only GTK3
toolkit, the ALSA audio backend, no PulseAudio/PipeWire/Wayland/WebRTC, no
D-Bus session requirement, and system NSPR/NSS/pixman/libpng/libffi. RLBox
WASM sandboxing is disabled (`--without-wasm-sandboxed-libraries`) because
Kelp ships no wasm32-wasi clang/sysroot; the affected media libraries are
compiled natively.

Because Firefox is large and slow, `.github/workflows/firefox.yml` builds it
separately from the base package run:

- checkout the published `pkg-repo` branch and let `scripts/stage-repo.sh`
  verify and unpack the needed `.prg` archives into `build/work/stage/<pkg>`;
- restore the cached base toolchain (`toolchain-v2-*`, same key as Build),
  the pinned Firefox tarball and a Firefox-specific ccache;
- install host build dependencies (`clang`/`libclang-dev` for bindgen, `nasm`,
  `nodejs`, `ccache`, Python venv/pip, and Rust stable >= 1.90) and pinned
  `cbindgen 0.29.4`;
- run `./scripts/build-packages.sh firefox`, which builds only Firefox, then
  `scripts/merge-repo.py` publishes the resulting `.prg` into `pkg-repo`
  without dropping the existing base packages.

The recipe stages the system NSS 3.135 headers, but then removes the staged
`include/nss/mozpkix/` copy: `--with-system-nss` still builds Firefox's
`mozpkix` static library from the in-tree NSS 3.125.1 snapshot, and all Firefox
sources must see those matching in-tree headers. NSS 3.135 adds ML-DSA pure
virtuals to `pkix::TrustDomain`, which would make Firefox's trust-domain
classes abstract and changes the vtable layout relative to the statically
linked in-tree library.

`scripts/lib.sh` puts the cross-toolchain `bin` directory on `PATH` before
adding the ccache masquerade directory, so the unprefixed `$TARGET-gcc/g++`
names resolve to the ccache symlinks rather than the real cross compiler. The
Firefox workflow restores `build/cache/ccache` and saves it even on failed runs
so a late compile error does not discard compiled objects.

The base `build.yml` publish step uses the same merge helper, so rebuilding the
base stack preserves the separately built Firefox package. The package is
opt-in and is not added to the default ISO.

## Current defaults

- ALSA is the only audio stack in the base image; PipeWire, WirePlumber and
  PulseAudio are not shipped there, but are available as opt-in packages (see
  [audio-stack.md](audio-stack.md)).
- Flatpak is not shipped in the live ISO or default install; the opt-in
  `flatpak` package stack is documented in [flatpak.md](flatpak.md).
- No D-Bus daemon is started by the IceWM/underterm desktop; libdbus-1 is
  present only for GTK3/ATK linkage.
- `firefox` remains opt-in: the Firefox workflow publishes it into `pkg-repo`,
  and users install it with `dive add firefox`.
