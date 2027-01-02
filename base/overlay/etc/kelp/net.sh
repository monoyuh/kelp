#!/bin/sh
# Configure wired Ethernet interfaces with DHCP. Started as a supervised
# service by kelp-init; when no wired NIC exists it stays asleep and
# costs almost nothing. Wireless is intentionally left to manual
# wpa_supplicant/udhcpc setup because there is no network manager.
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

HOSTNAME="${HOSTNAME:-$(cat /etc/hostname 2>/dev/null || echo kelp)}"
seen=" "
pids=""
stop=0

cleanup() {
    stop=1
    # shellcheck disable=SC2086
    [ -n "$pids" ] && kill $pids 2>/dev/null
    exit 0
}
trap cleanup TERM INT

while [ "$stop" = 0 ]; do
    for path in /sys/class/net/*; do
        [ -d "$path" ] || continue
        iface=${path##*/}
        [ "$iface" = "lo" ] && continue
        # Only physical devices; skip bridges, veth, tun/tap, etc.
        [ -e "$path/device" ] || continue
        # Leave wireless to manual wpa_supplicant/udhcpc setup.
        if [ -e "$path/wireless" ] || [ -e "$path/phy80211" ]; then
            continue
        fi
        case "$seen" in
            *" $iface "*) continue ;;
        esac
        seen="${seen}${iface} "
        ifconfig "$iface" up 2>/dev/null || true
        (
            while [ "$stop" = 0 ]; do
                udhcpc -f -q -n -i "$iface" -t 4 -T 2 -A 5 \
                    -x "hostname:$HOSTNAME" >/dev/null 2>&1
                sleep 5
            done
        ) &
        pids="$pids $!"
    done
    sleep 5 &
    wait $!
done
