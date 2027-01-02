#!/usr/bin/env bash
# Kelp Linux — build binary .prg packages into build/repo/.
#
# Usage: ./scripts/build-packages.sh [PACKAGE...]
#   With no arguments every package is built in dependency order.
#   Requires the toolchain from toolchain/build.sh and a Rust toolchain.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_toolchain
for tool in zstd tar python3 sha256sum cargo rustc; do
    command -v "$tool" >/dev/null 2>&1 || die "missing build tool: $tool"
done

export ROOT BUILD SOURCES TOOLCHAIN SYSROOT WORK REPO_OUT BIN_OUT KERNEL_OUT ARCH JOBS TARGET

ALL_PACKAGES=(glibc gcc-runtime busybox limine linux-firmware-amdgpu dive \
    kelp-init kelp-install kelp-net kernel \
    ca-certificates libnl openssl wpa_supplicant ncurses nano fastfetch \
    freedoom doomgeneric kelp-base \
    \
    expat zlib libpng freetype fontconfig dejavu-fonts \
    pcre2 libffi sqlite glib dbus harfbuzz \
    xorgproto libXau libXdmcp xcb-proto libxcb xtrans libX11 libXext libXrender \
    libXfixes imlib2 libXcursor libXrandr libXinerama libXcomposite libXdamage \
    libXi libICE libSM libXpm libXft libfontenc libXt libXmu libxkbfile \
    underterm icewm libXfont2 libelf libdrm libxshmfence libXxf86vm \
    mesa libepoxy libpciaccess libevdev libxcvt mtdev pixman glxcheck \
    xauth xkbcomp xkeyboard-config xorg-server \
    libXtst libxml2 gdk-pixbuf fribidi cairo pango at-spi2-core gtk3 \
    nspr nss alsa-lib \
    xf86-input-evdev xf86-video-fbdev xinit kelp-desktop \
    \
    xz zstd libcap libseccomp libarchive curl json-glib libfyaml libxmlb \
    appstream libgpg-error libassuan gpgme fuse3 bubblewrap xdg-dbus-proxy \
    libostree flatpak \
    \
    libxkbcommon xcb-util xcb-util-wm xcb-util-keysyms xcb-util-renderutil \
    xcb-util-image xcb-util-cursor startup-notification dmenu rofi)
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

    bash "$ROOT/scripts/pack-package.sh" \
        "$pkg" "$PKG_VERSION" "${PKG_DESCRIPTION:-}" "${PKG_LICENSE:-}" \
        "${PKG_DEPENDS:-}" "$stage"
done

python3 "$ROOT/scripts/make-index.py" "$REPO_OUT"
log "Repository ready: $REPO_OUT ($(du -sh "$REPO_OUT" | cut -f1))"
