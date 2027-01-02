#!/bin/sh
# No udev runs on Kelp, so devtmpfs creates device nodes root-only (0600).
# Kernel modules loaded asynchronously after rc (AMDGPU firmware, hotplugged
# USB keyboards/mice, sound cards) would otherwise stay root-only until the
# next boot. Run once from rc and hw-probe.sh, then as a supervised service
# so the desktop user can open DRM, VT, evdev and ALSA devices as soon as
# they appear.
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

fix_devices() {
    # One chmod per pass instead of one per node: unmatched globs are harmless
    # with the error output suppressed, and the polling service stays cheap.
    chmod 0666 /dev/fb0 /dev/tty0 /dev/dri/card* /dev/dri/render* \
        /dev/input/event* /dev/snd/* /dev/tty[0-9]* 2>/dev/null || true
}

if [ "${1:-}" = "--once" ]; then
    fix_devices
    exit 0
fi

trap 'exit 0' TERM INT
while :; do
    fix_devices
    sleep 2 &
    wait $! || true
done
