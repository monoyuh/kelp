#!/usr/bin/env bash
# Kelp Linux — assemble the live ISOs.
#
# Two profiles share the same kernel and binary repository:
#   main — the default live image: kelp-base, kernel, fastfetch, kelp-desktop.
#   wifi — the same image plus Intel Wi-Fi firmware and wpa_supplicant, for
#          machines with Intel wireless hardware.
#
# Each root filesystem is installed from the freshly built binary repository
# with `dive` itself (dogfooding: the same package manager users run), then
# packed as a zstd-compressed cpio initramfs so the kernel mounts it as root.
# A hybrid BIOS/UEFI ISO is produced with Limine per profile.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

DIVE="$BIN_OUT/dive"
[ -x "$DIVE" ] || die "missing $DIVE (run ./scripts/build-packages.sh first)"
[ -f "$KERNEL_OUT/vmlinuz-linux" ] || die "missing $KERNEL_OUT/vmlinuz-linux"
[ -f "$REPO_OUT/index.json" ] || die "missing $REPO_OUT/index.json"
for tool in cpio zstd xorriso; do
    command -v "$tool" >/dev/null 2>&1 || die "missing ISO build tool: $tool"
done

# Fetch/download Limine once; both ISO profiles use the same boot loader files.
fetch_source "limine-binary.tar.gz" \
    "https://github.com/limine-bootloader/limine/releases/download/v$LIMINE_VERSION/limine-binary.tar.gz"
LIMINE="$(extract_source "limine-binary.tar.gz" "limine-binary")"
if [ ! -x "$LIMINE/limine" ]; then
    log "Building the limine host tool"
    make -C "$LIMINE" limine >/dev/null
fi

pkg_installed() {
    printf '%s\n' "$INSTALLED" | awk -v p="$1" '$1 == p { found = 1 } END { exit !found }'
}

build_iso() {
    local profile="$1"; shift
    local rootfs isodir output release mod path
    case "$profile" in
        main)
            rootfs="$BUILD/iso-root"
            isodir="$BUILD/iso"
            output="$ROOT/kelp-$KELP_VERSION-x86_64.iso"
            ;;
        wifi)
            rootfs="$BUILD/iso-root-wifi"
            isodir="$BUILD/iso-wifi"
            output="$ROOT/kelp-$KELP_VERSION-x86_64-wifi.iso"
            ;;
        *)
            die "unknown ISO profile: $profile"
            ;;
    esac

    rm -rf "$rootfs" "$isodir"
    mkdir -p "$rootfs" "$isodir/boot" "$isodir/EFI/BOOT"

    log "Installing the $profile live root with dive"
    "$DIVE" --root "$rootfs" --repo "$REPO_OUT" --quiet add "$@"

    for path in bin/busybox bin/sh sbin/init init usr/bin/dive \
                usr/bin/kelp-install usr/bin/limine usr/share/limine/BOOTX64.EFI \
                lib64/ld-linux-x86-64.so.2 etc/kelp/services.toml \
                etc/kelp/rc etc/kelp/hw-probe.sh etc/kelp/perf.conf etc/kelp/zram.conf \
                usr/bin/kelp-perf usr/bin/kelp-zram usr/bin/kelp-bench \
                usr/bin/kelp-install-gui \
                boot/vmlinuz-linux \
                lib/firmware/amdgpu/polaris10_mc.bin \
                usr/bin/Xorg usr/bin/startx usr/bin/kelp-startx usr/bin/glxcheck \
                usr/bin/icewm usr/bin/underterm usr/bin/fastfetch \
                usr/share/icewm/themes/KelpAurora/default.theme \
                etc/skel/.icewm/preferences etc/skel/.icewm/menu \
                etc/skel/.icewm/keys etc/skel/.icewm/theme \
                root/.icewm/keys root/.icewm/theme; do
        [ -e "$rootfs/$path" ] || [ -L "$rootfs/$path" ] || die "$profile rootfs is missing /$path"
    done
    for tool in kelp-perf kelp-zram kelp-bench kelp-startx kelp-install-gui; do
        [ -x "$rootfs/usr/bin/$tool" ] || die "$profile rootfs is missing executable /usr/bin/$tool"
    done
    [ -e "$rootfs/lib64/libc.so.6" ] || [ -e "$rootfs/usr/lib/libc.so.6" ] \
        || die "$profile rootfs is missing libc.so.6"

    # Optional/launcher/Flatpak/Firefox/CA and build-only header packages must
    # never leak into either live rootfs through dependency drift.
    INSTALLED="$("$DIVE" --root "$rootfs" list)"
    printf '%s\n' "$INSTALLED"
    for pkg in flatpak firefox dmenu rofi ca-certificates \
               xorgproto xcb-proto xtrans \
               doomgeneric freedoom; do
        if pkg_installed "$pkg"; then
            die "$profile live rootfs unexpectedly includes $pkg"
        fi
    done
    for path in usr/bin/flatpak usr/bin/firefox usr/bin/dmenu usr/bin/rofi \
                usr/share/xcb; do
        [ ! -e "$rootfs/$path" ] || die "$profile live rootfs unexpectedly contains /$path"
    done

    case "$profile" in
        main)
            # The default ISO stays Wi-Fi-free: no supplicant, no libnl and no
            # iwlwifi firmware blobs.
            for pkg in wpa_supplicant libnl linux-firmware-iwlwifi; do
                if pkg_installed "$pkg"; then
                    die "main live rootfs unexpectedly includes $pkg"
                fi
            done
            for path in usr/sbin/wpa_supplicant usr/sbin/wpa_cli usr/sbin/wpa_passphrase; do
                [ ! -e "$rootfs/$path" ] || die "main live rootfs unexpectedly contains /$path"
            done
            if [ -n "$(find "$rootfs/lib/firmware" -maxdepth 1 -name 'iwlwifi-*' -print -quit 2>/dev/null)" ]; then
                die "main live rootfs unexpectedly contains iwlwifi firmware"
            fi
            ;;
        wifi)
            for pkg in linux-firmware-iwlwifi wpa_supplicant libnl; do
                pkg_installed "$pkg" || die "wifi live rootfs is missing $pkg"
            done
            for path in usr/sbin/wpa_supplicant usr/sbin/wpa_cli usr/sbin/wpa_passphrase \
                        etc/wpa_supplicant/wpa_supplicant.conf.example \
                        lib/firmware/iwlwifi-cc-a0-77.ucode \
                        lib/firmware/iwlwifi-bz-b0-fm-c0-101.ucode \
                        lib/firmware/iwlwifi-bz-b0-gf-a0.pnvm; do
                [ -e "$rootfs/$path" ] || die "wifi rootfs is missing /$path"
            done
            release="$(cat "$KERNEL_OUT/kernelrelease")"
            for mod in iwlwifi iwlmvm iwlmld iwldvm; do
                [ -n "$(find "$rootfs/usr/lib/modules/$release" -name "$mod.ko*" -print -quit 2>/dev/null)" ] \
                    || die "wifi rootfs is missing kernel module $mod"
            done
            ;;
    esac

    "$DIVE" --root "$rootfs" verify
    # Do not ship the package download cache inside the live initramfs.
    "$DIVE" --root "$rootfs" --quiet clean

    log "Building the $profile initramfs (zstd cpio of the root filesystem)"
    # /boot is included so the live system carries /boot/vmlinuz-linux, which
    # kelp-install copies to the installed system's EFI partition.
    (
        cd "$rootfs"
        find . -print0 | LC_ALL=C sort -z \
            | cpio --null -o --format=newc --owner=0:0 --reproducible 2>/dev/null
    ) | zstd -T0 -19 -q -f -o "$isodir/boot/initramfs-linux.img"

    cp "$LIMINE/limine-bios-cd.bin" "$LIMINE/limine-uefi-cd.bin" "$isodir/"
    cp "$LIMINE/limine-bios.sys" "$isodir/boot/"
    cp "$LIMINE/BOOTX64.EFI" "$isodir/EFI/BOOT/"
    cp "$KERNEL_OUT/vmlinuz-linux" "$isodir/boot/vmlinuz-linux"

    cat > "$isodir/limine.conf" <<'EOF'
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

    log "Building the $profile hybrid ISO with xorriso"
    rm -f "$output"
    xorriso -as mkisofs -R -r -J \
        -b limine-bios-cd.bin \
        -no-emul-boot -boot-load-size 4 -boot-info-table \
        --efi-boot limine-uefi-cd.bin \
        -efi-boot-part --efi-boot-image --protective-msdos-label \
        -volid KELP -iso-level 3 \
        -output "$output" \
        "$isodir" >/dev/null 2>&1

    "$LIMINE/limine" bios-install "$output" >/dev/null

    log "ISO ready: $output ($(du -h "$output" | cut -f1))"
}

build_iso main kelp-base kernel fastfetch kelp-desktop
build_iso wifi kelp-base kernel fastfetch kelp-desktop linux-firmware-iwlwifi wpa_supplicant
