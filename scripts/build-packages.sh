#!/usr/bin/env bash
# Kelp Linux — build binary .prg packages into build/repo/.
#
# Usage: ./scripts/build-packages.sh [PACKAGE...]
#   With no arguments every package is built in dependency order.
#   Requires the toolchain from toolchain/build.sh and a Rust toolchain.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=lib32.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib32.sh"

require_toolchain
for tool in zstd tar python3 sha256sum cargo rustc; do
    command -v "$tool" >/dev/null 2>&1 || die "missing build tool: $tool"
done

export ROOT BUILD SOURCES TOOLCHAIN SYSROOT WORK REPO_OUT BIN_OUT KERNEL_OUT ARCH JOBS TARGET
export TARGET32 TOOLCHAIN32 SYSROOT32 LIBDIR32 X86_32_ARCH

# The 32-bit i686 toolchain is only required for the full package set or
# when a lib32-* package is requested; targeted 64-bit builds skip it.
needs_toolchain32=0
if [ "$#" -eq 0 ]; then
    needs_toolchain32=1
else
    for pkg in "$@"; do
        case "$pkg" in
            lib32-*) needs_toolchain32=1 ;;
        esac
    done
fi
if [ "$needs_toolchain32" -eq 1 ]; then
    require_toolchain32
fi

ALL_PACKAGES=(glibc gcc-runtime busybox limine linux-firmware-amdgpu \
    linux-firmware-iwlwifi dive \
    kelp-init kelp-install kelp-net kernel \
    ca-certificates libnl openssl wpa_supplicant ncurses nano fastfetch \
    freedoom doomgeneric kelp-base \
    \
    expat zlib zstd libpng freetype fontconfig dejavu-fonts \
    pcre2 libffi sqlite glib dbus harfbuzz \
    xorgproto libXau libXdmcp xcb-proto libxcb xtrans libX11 libXext libXrender \
    libXfixes imlib2 libXcursor libXrandr libXinerama libXcomposite libXdamage \
    libXi libICE libSM libXpm libXft libfontenc libXt libXmu libxkbfile \
    underterm icewm libXfont2 libelf libdrm libxshmfence libXxf86vm \
    vulkan-headers vulkan-loader \
    mesa libepoxy libpciaccess libevdev libxcvt mtdev pixman glxcheck \
    \
    lib32-glibc lib32-gcc-runtime \
    lib32-zlib lib32-expat lib32-libelf lib32-libdrm \
    lib32-libXau lib32-libXdmcp lib32-libxcb \
    lib32-libX11 lib32-libXext lib32-libXfixes lib32-libXxf86vm \
    lib32-libxshmfence lib32-zstd lib32-vulkan-loader lib32-mesa \
    \
    xauth xkbcomp xkeyboard-config xorg-server \
    libXtst libxml2 gdk-pixbuf fribidi cairo pango at-spi2-core gtk3 \
    nspr nss alsa-lib \
    xf86-input-evdev xf86-video-fbdev xinit kelp-desktop \
    \
    xz libcap libseccomp libarchive curl json-glib libfyaml libxmlb \
    appstream libgpg-error libassuan gpgme fuse3 bubblewrap xdg-dbus-proxy \
    libostree flatpak \
    \
    libxkbcommon xcb-util xcb-util-wm xcb-util-keysyms xcb-util-renderutil \
    xcb-util-image xcb-util-cursor startup-notification dmenu rofi \
    \
    fftw libsndfile iniparser lua libltdl \
    pulseaudio pipewire wireplumber \
    libsigcpp glibmm cairomm pangomm atkmm gtkmm pavucontrol \
    libudev-zero libcups \
    afetch btop hyfetch cava vscodium)
if [ "$#" -gt 0 ]; then
    packages=("$@")
else
    packages=("${ALL_PACKAGES[@]}")
fi

contains() {
    local needle="$1"; shift
    local item
    for item in "$@"; do
        [ "$item" = "$needle" ] && return 0
    done
    return 1
}

# Copy a finished package stage to a runtime-only tree for packing. Kelp
# targets ship no compiler, so build-time development files are removed from
# the copy only; $WORK/stage/<pkg> stays intact because later recipes build
# against it through stage_deps_prefix.
prepare_runtime_stage() {
    local src="$1" dst="$2" path
    rm -rf "$dst"
    mkdir -p "$dst"
    cp -a "$src/." "$dst/"
    for path in usr/include \
                usr/lib/pkgconfig usr/lib32/pkgconfig \
                usr/share/pkgconfig \
                usr/share/aclocal usr/share/cmake \
                usr/lib/cmake usr/lib32/cmake \
                usr/share/gir-1.0 usr/share/vala \
                usr/lib/glib-2.0/include; do
        rm -rf "${dst:?}/$path"
    done
    # Static libraries and libtool archives anywhere in the tree (this also
    # covers /usr/lib32 and /lib).
    find "$dst" \( -type f -o -type l \) \( -name '*.a' -o -name '*.la' \) \
        -exec rm -f {} +
    # Startup objects (crt1.o, crti.o, ...) and other *.o under /usr/lib and
    # /usr/lib32. Kernel modules live in /usr/lib/modules and are .ko, never .o.
    for libdir in usr/lib usr/lib32; do
        if [ -d "$dst/$libdir" ]; then
            find "$dst/$libdir" -type f -name '*.o' \
                ! -path "$dst/usr/lib/modules/*" -exec rm -f {} +
        fi
    done
}

# ------------------------------------------------------------ Rust binaries
# Only needed when the requested package set includes a Rust tool. A targeted
# single-package build (for example `build-packages.sh firefox` in its own
# workflow) must not spend time compiling unrelated repo binaries.
if contains dive "${packages[@]}" || contains kelp-init "${packages[@]}" \
    || contains kelp-install "${packages[@]}" || contains kelp-net "${packages[@]}"; then
    mkdir -p "$BIN_OUT"
    log "Building Rust binaries (dive, kelp-init, kelp-install, kelp-netd, kelp-net) for $X86_64_LEVEL"
    RUSTFLAGS="${RUSTFLAGS:-} -C target-cpu=$X86_64_LEVEL" \
        cargo build --release --locked --manifest-path "$ROOT/Cargo.toml" \
        --bin dive --bin kelp-init --bin kelp-install --bin kelp-netd --bin kelp-net
    cp "$ROOT/target/release/dive" "$BIN_OUT/dive"
    cp "$ROOT/target/release/kelp-init" "$BIN_OUT/kelp-init"
    cp "$ROOT/target/release/kelp-install" "$BIN_OUT/kelp-install"
    cp "$ROOT/target/release/kelp-netd" "$BIN_OUT/kelp-netd"
    cp "$ROOT/target/release/kelp-net" "$BIN_OUT/kelp-net"
fi

# ------------------------------------------------------------------ kernel
if contains kernel "${packages[@]}"; then
    bash "$ROOT/scripts/build-kernel.sh"
fi

# ---------------------------------------------------------------- packages
mkdir -p "$REPO_OUT" "$REPO_OUT/.entries" "$REPO_OUT/$ARCH" "$WORK/stage"
for pkg in "${packages[@]}"; do
    recipe="$ROOT/packages/$pkg"
    [ -f "$recipe/meta.env" ] || die "no recipe for package '$pkg'"
    # shellcheck disable=SC1091
    unset PKG_VERSION PKG_DESCRIPTION PKG_LICENSE PKG_DEPENDS
    source "$recipe/meta.env"
    [ -n "${PKG_VERSION:-}" ] || die "$pkg: meta.env did not set PKG_VERSION"

    stage="$WORK/stage/$pkg"
    rm -rf "$stage"
    mkdir -p "$stage"
    log "Building package $pkg $PKG_VERSION"
    STAGE="$stage" PKG_NAME="$pkg" PKG_VERSION="$PKG_VERSION" bash "$recipe/build.sh"
    [ -n "$(ls -A "$stage")" ] || die "$pkg produced an empty stage"

    pack_stage="$WORK/pack/$pkg"
    prepare_runtime_stage "$stage" "$pack_stage"
    # Header-only build dependencies such as xorgproto and xtrans have no
    # runtime payload once filtered. Fall back to the full build stage so
    # they keep being published and consumers such as the Firefox workflow
    # can stage them from pkg-repo via stage-repo.sh. Check for files/symlinks
    # because removing usr/include can leave empty directories behind.
    if [ -z "$(find "$pack_stage" \( -type f -o -type l \) -print -quit)" ]; then
        log "$pkg: header-only package, packing full build stage for stage-repo consumers"
        pack_stage="$stage"
    fi
    bash "$ROOT/scripts/pack-package.sh" \
        "$pkg" "$PKG_VERSION" "${PKG_DESCRIPTION:-}" "${PKG_LICENSE:-}" \
        "${PKG_DEPENDS:-}" "$pack_stage"
done

python3 "$ROOT/scripts/make-index.py" "$REPO_OUT"
log "Repository ready: $REPO_OUT ($(du -sh "$REPO_OUT" | cut -f1))"
