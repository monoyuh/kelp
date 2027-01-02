#!/bin/sh
# One-shot hardware probe, launched in the background by /etc/kelp/rc once
# the root filesystem (and /lib/firmware) is mounted.
#
# amdgpu, HDA/USB audio drivers and Wi-Fi stacks are modules because installed
# systems have no initramfs. Probing them here instead of
# synchronously in rc keeps the console getty, network and dev-perms services
# from waiting on disk or firmware reads; every step is best-effort. A done
# marker lets kelp-startx wait briefly for amdgpu before choosing a DRM card.
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

DONE=/run/kelp-hw-probe.done
rm -f "$DONE" 2>/dev/null || true

has_amd_gpu() {
    for dev in /sys/bus/pci/devices/*; do
        [ -r "$dev/vendor" ] || continue
        [ "$(cat "$dev/vendor" 2>/dev/null)" = "0x1002" ] || continue
        case "$(cat "$dev/class" 2>/dev/null)" in
            0x03*) return 0 ;;
        esac
    done
    return 1
}

has_intel_wifi() {
    for dev in /sys/bus/pci/devices/*; do
        [ -r "$dev/vendor" ] || continue
        [ "$(cat "$dev/vendor" 2>/dev/null)" = "0x8086" ] || continue
        case "$(cat "$dev/class" 2>/dev/null)" in
            0x028*) return 0 ;;
        esac
    done
    return 1
}

# Intel firmware is optional; only probe the Intel driver when its firmware
# package has been installed.
has_iwlwifi_firmware() {
    for fw in /lib/firmware/iwlwifi-*.ucode; do
        [ -e "$fw" ] && return 0
    done
    return 1
}

has_rtw88_firmware() {
    [ -s /lib/firmware/rtw88/rtw8822b_fw.bin ]
}

# True once an amdgpu-bound DRM card node exists. Checking only for card0
# would stop too early on machines where simpledrm or another built-in DRM
# driver already owns card0 while amdgpu is still loading firmware.
amdgpu_ready() {
    for link in /sys/class/drm/card*/device/driver; do
        [ -L "$link" ] || continue
        target=$(readlink "$link" 2>/dev/null) || continue
        case "$target" in
            */amdgpu)
                card=${link%/device/driver}
                [ -e "/dev/dri/${card##*/}" ] && return 0
                ;;
        esac
    done
    return 1
}

if command -v modprobe >/dev/null 2>&1; then
    # Audio is ALSA-only with no udev to autoload PCI/USB sound modules.
    modprobe snd_hda_intel 2>/dev/null || true
    modprobe snd_usb_audio 2>/dev/null || true
    # Keep Intel Wi-Fi available when its optional firmware package is
    # installed; the hardware-targeted image instead ships RTL8822BU firmware.
    if has_intel_wifi && has_iwlwifi_firmware; then
        modprobe iwlwifi 2>/dev/null || true
        modprobe iwlmvm 2>/dev/null || true
        modprobe iwlmld 2>/dev/null || true
        modprobe iwldvm 2>/dev/null || true
    fi
    if has_rtw88_firmware; then
        modprobe rtw88_8822bu 2>/dev/null || true
    fi
    if has_amd_gpu && modprobe amdgpu 2>/dev/null; then
        # Firmware loading and modeset init can take a moment on spinning
        # disks. Poll with plain sleep 1 (BusyBox may not support fractional
        # sleeps) for up to 15s; a failed probe must never block boot.
        i=0
        while [ "$i" -lt 15 ] && ! amdgpu_ready; do
            sleep 1
            i=$((i + 1))
        done
    fi
fi

# Relax permissions on nodes created by the modules just loaded instead of
# waiting for the next dev-perms poll pass.
if [ -x /etc/kelp/dev-perms.sh ]; then
    /etc/kelp/dev-perms.sh --once 2>/dev/null || true
fi

: > "$DONE" 2>/dev/null || true
