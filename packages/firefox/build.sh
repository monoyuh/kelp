#!/usr/bin/env bash
# firefox — Mozilla Firefox ESR, built from the pinned source tarball.
# X11-only GTK3 browser with ALSA audio, system NSPR/NSS, pixman and libffi;
# bundled ICU/media codecs and bundled APNG-patched libpng, no PulseAudio, PipeWire,
# Wayland, D-Bus session requirement, updater, crash reporter or WebRTC in
# this first cut. Heavyweight: built by the separate Firefox CI workflow,
# not inside the base ALL_PACKAGES run.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "firefox-$FIREFOX_VERSION.source.tar.xz" \
    "https://archive.mozilla.org/pub/firefox/releases/$FIREFOX_VERSION/source/firefox-$FIREFOX_VERSION.source.tar.xz"
SRC="$(extract_source "firefox-$FIREFOX_VERSION.source.tar.xz" "firefox-${FIREFOX_VERSION%esr}")"

for tool in python3 clang cbindgen node cargo rustc pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "firefox: missing build tool $tool"
done

DEPS_PKGS=(zlib libpng pcre2 libffi sqlite expat freetype fontconfig harfbuzz
    pixman xorgproto xtrans libXau libXdmcp xcb-proto libxcb libX11 libXext
    libXrender libXfixes libXcursor libXrandr libXinerama libXcomposite
    libXdamage libXi libICE libSM libXt libXtst alsa-lib dbus libxml2 glib
    gdk-pixbuf cairo fribidi pango at-spi2-core libepoxy gtk3 nspr nss
    libdrm libXxf86vm mesa)
# The Firefox workflow checks out the published pkg-repo branch and points
# KELP_REPO_DIR at it, so the browser does not rebuild its whole dependency
# stack. In a full package build the same trees are already in build/work/stage.
if [ -n "${KELP_REPO_DIR:-}" ]; then
    bash "$ROOT/scripts/stage-repo.sh" "$KELP_REPO_DIR" "${DEPS_PKGS[@]}"
fi
DEPS="$WORK/firefox-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"
# --with-system-nss builds Firefox's mozpkix statically from the in-tree NSS
# snapshot (3.125.1), exported to obj/dist/include/nss/mozpkix. The staged
# system NSS 3.135 also ships mozpkix headers, and NSS_CFLAGS puts the staged
# include/nss directory first on the compiler search path, so every Firefox
# source file would otherwise compile against the newer headers. NSS 3.135
# adds two pure virtuals to pkix::TrustDomain (ML-DSA), which makes Firefox's
# TrustDomain subclasses abstract, and its TrustDomain vtable layout also
# differs from the statically linked in-tree mozpkix library. Remove the staged
# copy so all Firefox code consistently uses the in-tree headers matching the
# in-tree mozpkix implementation.
rm -rf "$DEPS/usr/include/nss/mozpkix"

# Mozilla's build picks target compilers by toolchain prefix when --target
# differs from the build host. Both machines are x86_64, so make the split
# explicit: target binaries use Kelp's glibc toolchain and staged libraries,
# while host tools (nsinstall, bindgen helpers, build scripts) must use the
# CI host compiler so they can run on the runner.
# Unqualified target tool names resolve through lib.sh's ccache shims first.
# Firefox's configure link tests do not inherit LDFLAGS, so pass the staged
# library path and rpath-link through the compiler command itself; otherwise
# transitive dependencies of staged shared libraries (e.g. libz behind
# libpng/gdk-pixbuf) cannot be resolved by the linker during checks.
TARGET_LINK_FLAGS="-L$DEPS/usr/lib -Wl,-rpath-link,$DEPS/usr/lib"
export CC="$TARGET-gcc $TARGET_LINK_FLAGS"
export CXX="$TARGET-g++ $TARGET_LINK_FLAGS"
export AR="$TARGET-ar"
export RANLIB="$TARGET-ranlib"
export STRIP="$TARGET-strip"
export HOST_CC=gcc
export HOST_CXX=g++
# Do not export HOST_CFLAGS/HOST_CXXFLAGS/HOST_LDFLAGS. Firefox's config.mk
# redefines HOST_CFLAGS/HOST_CXXFLAGS with _HOST_DEPEND_CFLAGS
# (-MD -MF .deps/$(@F).pp), and an inherited export flag makes make pass those
# makefile-only dependency flags to Cargo/cc-rs, which then fails trying to
# open .deps/force-cargo-library-build.pp inside Cargo's build directory.
# Firefox supplies its own default host optimization (-O2) when these are unset.

# This is a same-arch cross build: configure host/target differ, but rustc's
# host triple (x86_64-unknown-linux-gnu) equals the target triple. Cargo then
# uses the target linker wrapper for host build scripts and proc macros too,
# linking them against Kelp's newer glibc (2.44) so they cannot execute on the
# CI host's older glibc. Rust target artifacts here are staticlibs (no linker
# invocation); only host build-script/proc-macro binaries are linked by cargo.
# Make cargo-linker use the CI host compiler for those binaries. The patch is
# idempotent because extracted source trees may be reused.
python3 - "$SRC/build/cargo-linker" <<'PY_PATCH_CARGO_LINKER'
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()
if "KELP_CARGO_HOST_LD" not in text:
    replacements = [
        (
            'wrap_ld = os.environ["MOZ_CARGO_WRAP_LD"]',
            'wrap_ld = os.environ.get("KELP_CARGO_HOST_LD", os.environ["MOZ_CARGO_WRAP_LD"])',
        ),
        (
            '        wrap_ld = os.environ["MOZ_CARGO_WRAP_LD_CXX"]',
            '        wrap_ld = os.environ.get("KELP_CARGO_HOST_LD_CXX", os.environ["MOZ_CARGO_WRAP_LD_CXX"])',
        ),
        (
            'args.extend(split(os.environ["MOZ_CARGO_WRAP_LDFLAGS"]))',
            'args.extend(split(os.environ.get("KELP_CARGO_HOST_LDFLAGS", os.environ["MOZ_CARGO_WRAP_LDFLAGS"])))',
        ),
    ]
    for old, new in replacements:
        if old not in text:
            sys.exit(f"cargo-linker patch: pattern not found: {old}")
        text = text.replace(old, new, 1)
    path.write_text(text)
PY_PATCH_CARGO_LINKER
export KELP_CARGO_HOST_LD=gcc
export KELP_CARGO_HOST_LD_CXX=g++
export KELP_CARGO_HOST_LDFLAGS=


# Kelp's cross GCC already defaults to the x86-64-v3 (Haswell) baseline, but
# rustc's x86_64-unknown-linux-gnu target still defaults to baseline x86-64
# (SSE2). Firefox's Rust crates (style, layout, WebRender, XPCOM glue) are a
# large share of the browser, so build them for the same AVX2/FMA/BMI2 floor
# the rest of Kelp requires. rust.mk appends this environment RUSTFLAGS to
# target recipes only; host build-script/proc-macro recipes override it, so
# host tools stay portable to the build machine.
export RUSTFLAGS="${RUSTFLAGS:-} -C target-cpu=$X86_64_LEVEL"

OBJ="$SRC/obj-kelp"
rm -rf "$OBJ"
MOZCONFIG="$WORK/firefox-mozconfig"
cat > "$MOZCONFIG" <<EOF_MOZCONFIG
# Target is Kelp's glibc cross toolchain; host tools stay on the runner gcc.
# Mozilla parses a bare x86_64-linux-gnu triple as vendor "linux" and OS
# "gnu" rather than GNU/Linux, so give configure canonical GNU triples while
# keeping host and target distinct (a cross build).
ac_add_options --host=x86_64-pc-linux-gnu
ac_add_options --target=x86_64-unknown-linux-gnu
ac_add_options --prefix=/usr

ac_add_options --enable-application=browser
ac_add_options --enable-release
ac_add_options --enable-optimize=-O3
ac_add_options --disable-debug
ac_add_options --disable-debug-symbols
ac_add_options --disable-tests
ac_add_options --disable-rust-tests
ac_add_options --disable-crashreporter
ac_add_options --disable-updater
ac_add_options --disable-webrtc

# X11 GTK3 desktop, ALSA-only audio, no session daemon required.
ac_add_options --enable-default-toolkit=cairo-gtk3-x11-only
ac_add_options --enable-audio-backends=alsa
ac_add_options --enable-alsa
ac_add_options --disable-pulseaudio
ac_add_options --disable-synth-speechd
ac_add_options --disable-dbus
ac_add_options --disable-necko-wifi
# Kelp has no wasm32-wasi clang/sysroot toolchain; build the RLBox
# sandboxable libraries (graphite, ogg, hunspell, expat, woff2, soundtouch)
# natively instead of fetching Mozilla's wasi sysroot.
ac_add_options --without-wasm-sandboxed-libraries

# Kelp-owned libraries where the version/ABI is stable. ICU, media codecs,
# xcb/X11 helpers and the remaining bundled bits come from the Firefox tree.
ac_add_options --with-system-nspr
ac_add_options --with-system-nss
ac_add_options --with-system-pixman
ac_add_options --with-system-ffi
# Kelp's system libpng has no APNG symbols (png_get_acTL); use Firefox's
# bundled APNG-patched libpng instead of --with-system-png.

mk_add_options MOZ_OBJDIR=$OBJ
mk_add_options MOZ_MAKE_FLAGS="-j$JOBS"
EOF_MOZCONFIG

# lib.sh exports SYSROOT as the cross compiler's sysroot. Firefox treats a
# SYSROOT environment variable as --with-sysroot and then replaces the staged
# PKG_CONFIG_LIBDIR with that sysroot's pkgconfig directories, hiding every
# staged dependency (alsa, GTK3, ...). The cross gcc already knows its sysroot,
# so unset it and let configure inherit the staged pkg-config environment.
unset SYSROOT

export MOZCONFIG
export MOZ_OBJDIR="$OBJ"
export MOZ_MAKE_FLAGS="-j$JOBS"
# Do not let mach bootstrap try to download another compiler/sysroot.
unset MOZ_AUTOMATION
export MOZBUILD_STATE_PATH="$WORK/firefox-mozbuild-state"
mkdir -p "$MOZBUILD_STATE_PATH"

cd "$SRC"
./mach build
DESTDIR="$STAGE" ./mach install

rm -rf "$STAGE/usr/lib/firefox/README.txt"
[ -x "$STAGE/usr/lib/firefox/firefox" ] \
    || die "firefox: missing /usr/lib/firefox/firefox after install"
[ -e "$STAGE/usr/bin/firefox" ] || [ -L "$STAGE/usr/bin/firefox" ] \
    || die "firefox: missing /usr/bin/firefox symlink after install"

# Desktop launcher and icon for IceWM/XDG menus. Unofficial branding is used;
# no mozilla.org trademark artifacts are redistributed.
install -d "$STAGE/usr/share/applications" \
    "$STAGE/usr/share/icons/hicolor/128x128/apps"
cat > "$STAGE/usr/share/applications/firefox.desktop" <<'EOF_DESKTOP'
[Desktop Entry]
Name=Firefox
GenericName=Web Browser
Comment=Browse the World Wide Web
Exec=/usr/bin/firefox %u
Icon=firefox
Terminal=false
Type=Application
Categories=Network;WebBrowser;
MimeType=text/html;text/xml;application/xhtml+xml;x-scheme-handler/http;x-scheme-handler/https;
StartupNotify=true
EOF_DESKTOP
install -m 0644 "$SRC/browser/branding/unofficial/default128.png" \
    "$STAGE/usr/share/icons/hicolor/128x128/apps/firefox.png"
echo "firefox: staged $FIREFOX_VERSION"
