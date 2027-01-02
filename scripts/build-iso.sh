#!/usr/bin/env bash
# Kelp Linux — assemble the live ISO.
#
# The root filesystem is installed from the freshly built binary repository
# with `dive` itself (dogfooding: the same package manager users run), then
# packed as a zstd-compressed cpio initramfs so the kernel mounts it as root.
# The single live image includes Intel Wi-Fi firmware and wpa_supplicant, so
# supported wireless hardware works out of the box without a second ISO.
# A hybrid BIOS/UEFI ISO is produced with Limine.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

DIVE="$BIN_OUT/dive"
[ -x "$DIVE" ] || die "missing $DIVE (run ./scripts/build-packages.sh first)"
[ -f "$KERNEL_OUT/vmlinuz-linux" ] || die "missing $KERNEL_OUT/vmlinuz-linux"
[ -f "$KERNEL_OUT/kernelrelease" ] || die "missing $KERNEL_OUT/kernelrelease"
[ -f "$REPO_OUT/index.json" ] || die "missing $REPO_OUT/index.json"
for tool in cpio zstd xorriso; do
    command -v "$tool" >/dev/null 2>&1 || die "missing ISO build tool: $tool"
done

ROOTFS="$BUILD/iso-root"
ISO_DIR="$BUILD/iso"
OUTPUT="$ROOT/kelp-$KELP_VERSION-x86_64.iso"

rm -rf "$ROOTFS" "$ISO_DIR"
mkdir -p "$ROOTFS" "$ISO_DIR/boot" "$ISO_DIR/EFI/BOOT"

log "Installing the base system into the live root with dive"
"$DIVE" --root "$ROOTFS" --repo "$REPO_OUT" --quiet add \
    kelp-base kernel fastfetch kelp-desktop \
    linux-firmware-iwlwifi wpa_supplicant \
    lib32-glibc lib32-gcc-runtime lib32-zlib lib32-zstd lib32-expat \
    lib32-libelf lib32-libdrm lib32-libXau lib32-libXdmcp lib32-libxcb \
    lib32-libX11 lib32-libXext lib32-libXfixes lib32-libXxf86vm \
    lib32-libxshmfence lib32-vulkan-loader lib32-mesa

for path in bin/busybox bin/sh sbin/init init usr/bin/dive \
            usr/bin/kelp-install usr/bin/limine usr/share/limine/BOOTX64.EFI \
            lib64/ld-linux-x86-64.so.2 lib/ld-linux.so.2 lib/libc.so.6 etc/kelp/services.toml \
            etc/kelp/rc etc/kelp/hw-probe.sh etc/kelp/perf.conf etc/kelp/zram.conf \
            usr/bin/kelp-perf usr/bin/kelp-zram usr/bin/kelp-bench \
            usr/bin/kelp-install-gui \
            usr/bin/kelp-netd usr/bin/kelp-net etc/kelp/udhcpc.script \
            boot/vmlinuz-linux \
            lib/firmware/amdgpu/polaris10_mc.bin \
            lib/firmware/iwlwifi-cc-a0-77.ucode \
            lib/firmware/iwlwifi-bz-b0-fm-c0-101.ucode \
            lib/firmware/iwlwifi-bz-b0-gf-a0.pnvm \
            usr/sbin/wpa_supplicant usr/sbin/wpa_cli usr/sbin/wpa_passphrase \
            etc/wpa_supplicant/wpa_supplicant.conf.example \
            usr/bin/Xorg usr/bin/startx usr/bin/kelp-startx usr/bin/glxcheck \
            usr/lib/libGL.so.1 usr/lib/libEGL.so.1 usr/lib/libgbm.so.1 \
            usr/lib/dri/radeonsi_dri.so \
            usr/lib/libvulkan.so.1 usr/lib/libvulkan_radeon.so \
            usr/share/vulkan/icd.d/radeon_icd.x86_64.json \
            usr/bin/icewm usr/bin/underterm usr/bin/fastfetch \
            usr/lib32/libvulkan.so.1 usr/lib32/libvulkan_radeon.so \
            usr/lib32/libGL.so.1 usr/lib32/libEGL.so.1 usr/lib32/libgbm.so.1 \
            usr/lib32/dri/radeonsi_dri.so usr/lib32/libdrm_amdgpu.so.1 \
            usr/share/vulkan/icd.d/radeon_icd.i686.json \
            usr/share/icewm/themes/KelpAurora/default.theme \
            etc/skel/.icewm/preferences etc/skel/.icewm/menu \
            etc/skel/.icewm/keys etc/skel/.icewm/theme \
            root/.icewm/keys root/.icewm/theme; do
    [ -e "$ROOTFS/$path" ] || [ -L "$ROOTFS/$path" ] || die "rootfs is missing /$path"
done
for tool in kelp-perf kelp-zram kelp-bench kelp-startx kelp-install-gui kelp-netd kelp-net; do
    [ -x "$ROOTFS/usr/bin/$tool" ] || die "rootfs is missing executable /usr/bin/$tool"
done
for tool in wpa_supplicant wpa_cli wpa_passphrase; do
    [ -x "$ROOTFS/usr/sbin/$tool" ] || die "rootfs is missing executable /usr/sbin/$tool"
done
[ -e "$ROOTFS/lib64/libc.so.6" ] || [ -e "$ROOTFS/usr/lib/libc.so.6" ] \
    || die "rootfs is missing libc.so.6"

# Optional/launcher/Flatpak/Firefox/CA and build-only header packages must
# never leak into the live rootfs through dependency drift.
INSTALLED="$("$DIVE" --root "$ROOTFS" list)"
printf '%s\n' "$INSTALLED"
pkg_installed() {
    printf '%s\n' "$INSTALLED" | awk -v p="$1" '$1 == p { found = 1 } END { exit !found }'
}
for pkg in flatpak firefox dmenu rofi ca-certificates \
           xorgproto xcb-proto xtrans vulkan-headers \
           doomgeneric freedoom \
           fftw libsndfile iniparser lua libltdl pulseaudio pipewire wireplumber \
           libsigcpp glibmm cairomm pangomm atkmm gtkmm pavucontrol \
           libudev-zero libcups afetch btop hyfetch cava vscodium; do
    if pkg_installed "$pkg"; then
        die "live rootfs unexpectedly includes $pkg"
    fi
done
for path in usr/bin/flatpak usr/bin/firefox usr/bin/dmenu usr/bin/rofi \
            usr/share/xcb usr/include/vulkan; do
    [ ! -e "$ROOTFS/$path" ] || die "live rootfs unexpectedly contains /$path"
done

# 64-bit Vulkan: the loader and Mesa's RADV ICD must be installed together;
# RADV's only manifest must point at the installed ICD library.
for pkg in mesa zstd vulkan-loader; do
    pkg_installed "$pkg" || die "live rootfs is missing $pkg"
done
grep -q '"/usr/lib/libvulkan_radeon.so"' \
    "$ROOTFS/usr/share/vulkan/icd.d/radeon_icd.x86_64.json" \
    || die "RADV ICD manifest does not reference /usr/lib/libvulkan_radeon.so"
# 32-bit multilib graphics stack: 32-bit games need the 32-bit Vulkan loader
# and Mesa RADV (ICD + manifest), the radeonsi DRI driver for OpenGL, and the
# 32-bit X11/drm/libc dependencies. The i686 loader/runtime lives in /lib and
# all 32-bit libraries live in /usr/lib32, never /usr/lib.
for pkg in lib32-glibc lib32-gcc-runtime lib32-zlib lib32-zstd lib32-expat \
           lib32-libelf lib32-libdrm lib32-libXau lib32-libXdmcp \
           lib32-libxcb lib32-libX11 lib32-libXext lib32-libXfixes \
           lib32-libXxf86vm lib32-libxshmfence lib32-vulkan-loader \
           lib32-mesa; do
    pkg_installed "$pkg" || die "live rootfs is missing $pkg"
done
grep -q '"/usr/lib32/libvulkan_radeon.so"' \
    "$ROOTFS/usr/share/vulkan/icd.d/radeon_icd.i686.json" \
    || die "32-bit RADV ICD manifest does not reference /usr/lib32/libvulkan_radeon.so"
# Verify ELF class/machine on the key 32-bit binaries.
for elf in usr/lib32/libvulkan_radeon.so usr/lib32/libvulkan.so.1 \
           usr/lib32/libGL.so.1 usr/lib32/dri/radeonsi_dri.so \
           usr/lib32/libdrm_amdgpu.so.1; do
    readelf -h "$ROOTFS/$elf" | grep -q 'ELF32' \
        || die "live rootfs /$elf is not a 32-bit ELF"
    readelf -h "$ROOTFS/$elf" | grep -q 'Intel 80386' \
        || die "live rootfs /$elf is not an i386 ELF"
done
# 32-bit development files must not leak into the live image.
for path in usr/lib32/pkgconfig usr/lib32/cmake usr/lib/pkgconfig; do
    [ ! -e "$ROOTFS/$path" ] || die "live rootfs unexpectedly contains /$path"
done
if find "$ROOTFS/usr/lib32" \( -name '*.a' -o -name '*.la' -o -name '*.o' \) \
        -print -quit 2>/dev/null | grep -q .; then
    die "live rootfs /usr/lib32 contains development archives or objects"
fi

# Intel Wi-Fi support is part of the single live image: firmware, supplicant
# and the modular iwlwifi family must all be present and installable.
for pkg in linux-firmware-iwlwifi wpa_supplicant libnl openssl; do
    pkg_installed "$pkg" || die "live rootfs is missing $pkg"
done
firmware_count="$(find "$ROOTFS/lib/firmware" -maxdepth 1 -type f \
    \( -name 'iwlwifi-*.ucode' -o -name 'iwlwifi-*.pnvm' \) | wc -l)"
[ "$firmware_count" -eq 51 ] \
    || die "live rootfs has $firmware_count iwlwifi firmware files (expected 51)"
release="$(cat "$KERNEL_OUT/kernelrelease")"
for mod in cfg80211 mac80211 iwlwifi iwlmvm iwlmld iwldvm; do
    [ -n "$(find "$ROOTFS/usr/lib/modules/$release" -name "$mod.ko*" -print -quit 2>/dev/null)" ] \
        || die "live rootfs is missing kernel module $mod"
done

"$DIVE" --root "$ROOTFS" verify
# Do not ship the package download cache inside the live initramfs.
"$DIVE" --root "$ROOTFS" --quiet clean

log "Building the initramfs (zstd cpio of the root filesystem)"
# /boot is included so the live system carries /boot/vmlinuz-linux, which
# kelp-install copies to the installed system's EFI partition.
(
    cd "$ROOTFS"
    find . -print0 | LC_ALL=C sort -z \
        | cpio --null -o --format=newc --owner=0:0 --reproducible 2>/dev/null
) | zstd -T0 -19 -q -f -o "$ISO_DIR/boot/initramfs-linux.img"

# ------------------------------------------------------------------- Limine
fetch_source "limine-binary.tar.gz" \
    "https://github.com/limine-bootloader/limine/releases/download/v$LIMINE_VERSION/limine-binary.tar.gz"
LIMINE="$(extract_source "limine-binary.tar.gz" "limine-binary")"
if [ ! -x "$LIMINE/limine" ]; then
    log "Building the limine host tool"
    make -C "$LIMINE" limine >/dev/null
fi

cp "$LIMINE/limine-bios-cd.bin" "$LIMINE/limine-uefi-cd.bin" "$ISO_DIR/"
cp "$LIMINE/limine-bios.sys" "$ISO_DIR/boot/"
cp "$LIMINE/BOOTX64.EFI" "$ISO_DIR/EFI/BOOT/"
cp "$KERNEL_OUT/vmlinuz-linux" "$ISO_DIR/boot/vmlinuz-linux"

cat > "$ISO_DIR/limine.conf" <<'EOF'
# Kelp Linux live ISO
timeout: 2
default_entry: 1
serial: yes
serial_baudrate: 115200

# Use the ISO volume label rather than boot(): on the live medium. Under UEFI,
# Limine's boot(): resolves to the small El Torito FAT image (which only holds
# BOOTX64.EFI), not the ISO filesystem containing the kernel and initramfs.
# fslabel() works for both the BIOS and UEFI boot paths.
/Kelp Linux (live)
    protocol: linux
    kernel_path: fslabel(KELP):/boot/vmlinuz-linux
    module_path: fslabel(KELP):/boot/initramfs-linux.img
    cmdline: rdinit=/sbin/init initramfs_options=size=75% console=tty0 console=ttyS0,115200 preempt=full mitigations=off nokaslr nowatchdog loglevel=4

/Kelp Linux (verbose)
    protocol: linux
    kernel_path: fslabel(KELP):/boot/vmlinuz-linux
    module_path: fslabel(KELP):/boot/initramfs-linux.img
    cmdline: rdinit=/sbin/init initramfs_options=size=75% console=tty0 console=ttyS0,115200 preempt=full mitigations=off nokaslr nowatchdog loglevel=7
EOF

log "Building the hybrid ISO with xorriso"
rm -f "$OUTPUT"
xorriso -as mkisofs -R -r -J \
    -b limine-bios-cd.bin \
    -no-emul-boot -boot-load-size 4 -boot-info-table \
    --efi-boot limine-uefi-cd.bin \
    -efi-boot-part --efi-boot-image --protective-msdos-label \
    -volid KELP -iso-level 3 \
    -output "$OUTPUT" \
    "$ISO_DIR" >/dev/null 2>&1

"$LIMINE/limine" bios-install "$OUTPUT" >/dev/null

log "ISO ready: $OUTPUT ($(du -h "$OUTPUT" | cut -f1))"
