# Firefox dependency plan (0.6 desktop)

Firefox is the last large desktop application planned for 0.6. It is **not**
part of the default base install and is not staged in `ALL_PACKAGES` yet; this
note records the dependency order and flags to validate before recipes are
added. Kelp stays glibc-only and source-built: no distro browsers, no bundled
Rust/Cargo downloads, and no default PipeWire/Flatpak/D-Bus daemon requirement.

## Staged recipes (not yet in `ALL_PACKAGES`)

These recipes are pinned and committed but are deliberately still outside
`ALL_PACKAGES` so the 0.6 desktop run is not blocked by an untested new
package. Add them in this order once the desktop ISO is green and each one
has built in CI:

| Package | Pin | Recipe notes |
| --- | --- | --- |
| `pcre2` | 10.50 | autotools; 8-bit library only, JIT enabled; `libpcre2-8.pc` + `pcre2.h` |
| `libffi` | 3.8.3 | autotools; shared `libffi.so.8`, docs off, static archive removed |
| `sqlite` | 3.55.0 | autotools; shared `libsqlite3.so.0`, threadsafe, FTS3/4/5 + RTREE + JSON + math/session (`--all`), no readline |
| `glib` | 2.90.3 | meson; GLib/GObject/GIO/GModule shared libs; pcre2 + libffi + zlib; introspection, NLS, libmount, SELinux, xattr, libelf, sysprof, docs and tests off |
| `dbus` | 1.16.6 | meson; libdbus-1 + dbus-daemon; systemd, SELinux, AppArmor, libaudit, X11 autolaunch, docs, tools and tests off; no bus is started by default |
| `gdk-pixbuf` | 2.44.8 | meson; PNG loader only (`builtin_loaders=png`), JPEG/TIFF/GIF/others/thumbnailer off; GLib + libpng |
| `cairo` | 1.18.6 | meson; PNG/zlib/FreeType/Fontconfig/Xlib-Xrender + cairo-gobject; xcb, tee, spectre, symbol lookup, tests and docs off |
| `fribidi` | 1.0.18 | meson; libfribidi.so.0 only, docs/tests/CLI off; hard Pango dependency |
| `pango` | 1.90.0 | meson; Pango/PangoCairo/PangoFT2 with GLib, Cairo, FreeType, Fontconfig, HarfBuzz and FriBidi; introspection/docs/libthai/sysprof off |
| `libxml2` | 2.15.4 | meson; libxml2.so.2 + tools; docs/Python/ICU/readline/debug shell off; needed by at-spi2-core |
| `libXtst` | 1.2.6 | autotools; XTEST/RECORD client library; specs/docs off; needed by at-spi2-core X11 bridge |
| `at-spi2-core` | 2.62.2 | meson; full ATK + atspi + atk-bridge (GTK3 X11 hard-requires atk-bridge-2.0); systemd/SELinux/introspection/docs/gtk2 module off; dbus-daemon path `/usr/bin/dbus-daemon` |
| `libepoxy` | 1.5.10 | meson; X11 on, GLX/EGL off until Mesa/EGL exists; docs/tests off |
| `gtk3` | 3.24.43 | meson; X11 backend only, builtin XIM immodule; Wayland/Broadway/Windows/Quartz, CUPS/colord, tracker, introspection, docs, demos/examples/tests off |
| `nspr` | 4.41 | out-of-tree autotools cross build; host gcc builds nsinstall, target builds libnspr4/libplc4/libplds4; IPv6/pthreads, debug off |
| `nss` | 3.135 | NSS gyp+ninja build with `--opt --disable-tests --system-sqlite`, system NSPR from staged prefix, `-Dsign_libs=0` (no target shlibsign run on host); needs host `gyp` in CI; installs libnss3/libssl3/libsmime3/libnssutil3/libsoftokn3/libfreebl3/libnssckbi + tools and nss.pc |
| `alsa-lib` | 1.2.16.1 | autotools; libasound + ALSA plugins/config; Python, resmgr, static archives off; ALSA-only default audio (no PulseAudio/PipeWire) |

Before adding `pango`, rebuild `harfbuzz` with `-Dgobject=enabled` and add
`glib` to its dependency list: Pango 1.90 requires `harfbuzz-gobject`
unconditionally. Move `glib` (and its `pcre2`/`libffi` deps) ahead of
`harfbuzz` in `ALL_PACKAGES` at that point. `libharfbuzz.so` itself still does
not link GLib; only the companion `libharfbuzz-gobject.so` does.

Next to stage after those build: `icu`, then Firefox itself (with NSPR/NSS now
staged). Full at-spi2-core adds `dbus`, `libxml2` and `libXtst` to the Firefox
dependency set only; the default IceWM/underterm desktop still does not link
or start D-Bus. ICU cross-compiles only after a host ICU build, so either add
a two-stage host/target recipe or use Firefox's bundled ICU first and add
system ICU later.
The GLib recipe intentionally disables xattr and libelf support; if a later
GTK/Firefox configure check requires either, add the small dependency/flag
rather than enabling a daemon stack.


## Already available

The X11 stack supplies most of the graphics/font layer Firefox links against:

`glibc zlib libpng freetype fontconfig expat openssl harfbuzz pixman libdrm`
`xorgproto xtrans libXau libXdmcp xcb-proto libxcb libX11 libXext libXrender`
`libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi`
`libICE libSM libXpm libXft libfontenc libXt libXmu libxkbfile`

The X11 stack also ships `dejavu-fonts` for default UI text rendering.

## Layer 1 — low-level libraries

| Package | Upstream role | Notes |
| --- | --- | --- |
| `pcre2` | regex engine required by GLib | 8-bit shared library only (`libpcre2-8`), JIT enabled |
| `libffi` | FFI closures used by GObject | needed even with introspection disabled |
| `sqlite` | storage engine used by Firefox | use the upstream autoconf tarball; threadsafe, no Tcl shell |
| `icu` | Unicode/Intl data | build shared `libicuuc`/`libicui18n`/`libicudata`; samples/tests off |
| `alsa-lib` | ALSA audio backend for Firefox/Cubeb | optional for first browser build, but 0.6 default audio is ALSA-only |
| `libXScrnSaver` | X11 screensaver extension | check whether Firefox configure requires it with Wayland disabled |

## Layer 2 — GLib family

| Package | Depends on | Notes |
| --- | --- | --- |
| `glib` | `pcre2 libffi zlib` | disable introspection, NLS, libmount, SELinux, xattr and tests for the first cut |
| `dbus` | `expat` | libdbus-1 + dbus-daemon; no bus started by default; revisit session bus integration when Firefox needs it |
| `gdk-pixbuf` | `glib libpng` | PNG loader only; disable GIF/JPEG/TIFF and optional loaders until separate packages exist |
| `cairo` | `pixman freetype fontconfig libpng libX11 libXrender glib` | Xlib/Xrender + PNG + cairo-gobject; xcb, GL/EGL, script, tools and tests off |
| `pango` | `glib freetype fontconfig harfbuzz fribidi cairo` | needs `harfbuzz-gobject`; disable introspection, docs, libthai and tests |
| `at-spi2-core` | `glib dbus libxml2 libX11 libXext libXi libXtst` | ATK + atspi + atk-bridge (GTK3 X11 requires atk-bridge-2.0); systemd/SELinux off, no bus started by default |

## Layer 3 — GTK3 and TLS/runtime

| Package | Depends on | Notes |
| --- | --- | --- |
| `gtk3` | `glib cairo pango gdk-pixbuf atk` + X11 libs | X11 backend only (`wayland_backend=false`); disable CUPS, colord, cloudproviders, tracker, introspection, demos/tests; GTK3 is the toolkit Firefox uses, not a full GNOME stack |
| `nspr` | glibc | NSPR platform layer |
| `nss` | `nspr sqlite zlib` | NSS/NSS tools via gyp+ninja (`--with-system-nspr --system-sqlite`); host `gyp` is only a CI build tool, not a target package |
| `libxkbcommon` | `xkeyboard-config` | optional X11 keymap helper; add if Firefox/GTK configure asks for it |

## Layer 4 — Firefox

Pin the Firefox release and source tarball in `config/versions.env` and
`config/sources.sha256` like every other package. Build in-tree with the
Kelp cross toolchain and Rust (`cargo`/`rustc` already supported), using a
`mozconfig` that selects the X11 GTK3 toolkit and avoids optional daemons:

- `--enable-application=browser --enable-release --enable-optimize --disable-debug`
- `--disable-tests --disable-rust-tests --disable-crashreporter`
- `--enable-default-toolkit=cairo-gtk3 --disable-wayland --disable-pulseaudio`
- system libraries where stable (`--with-system-nspr --with-system-nss`,
  `--with-system-icu`, `--with-system-pixman`, `--with-system-zlib`); let
  Firefox bundle its own media/codec libraries rather than adding codec packs
- disable updater, telemetry-only services/experiments that pull network
  dependencies, and any optional PipeWire/Flatpak integration for the first cut

After the package builds, add a minimal `.desktop` launcher and an IceWM menu
entry, install Firefox via `dive`, and test on the live desktop (not in the
default base). The release artifact must remain reproducible from pinned
sources; no host browser binary is copied into the image.
