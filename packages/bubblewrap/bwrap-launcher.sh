#!/bin/sh
# Kelp: bubblewrap's sandbox setup pivot_roots into a fresh root. On the live
# ISO / is the kernel initramfs rootfs, whose namespace root cannot be used
# with pivot_root(2), so bwrap fails with "bwrap: pivot_root: Invalid
# argument". If / is rootfs, enter a private mount namespace, stack a
# recursive bind mount of / on a scratch directory and chroot into it; the
# real bwrap then pivots off that attached mount as usual. Installed systems
# use a normal disk root and take the direct path.
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

real=/usr/libexec/bubblewrap/bwrap

case "$1" in
    --version|--help|-h)
        exec "$real" "$@"
        ;;
esac

root_type=
if [ -r /proc/mounts ]; then
    while read -r _dev _mnt _type _rest; do
        if [ "$_mnt" = / ]; then
            root_type=$_type
            break
        fi
    done < /proc/mounts
fi

if [ "$root_type" != rootfs ]; then
    exec "$real" "$@"
fi

if [ "$(id -u)" = 0 ]; then
    state=/run/.bwrap-rootfs
    mkdir -p "$state" 2>/dev/null || exec "$real" "$@"
    exec unshare -m sh -c '
        state=$1
        real=$2
        shift 2
        mount --rbind / "$state" || exit 1
        exec chroot "$state" "$real" "$@"
    ' bwrap "$state" "$real" "$@"
fi

state=/tmp/.bwrap-rootfs.$(id -u)
mkdir -p "$state" 2>/dev/null || exec "$real" "$@"
exec unshare -Urm sh -c '
    state=$1
    real=$2
    shift 2
    mount --rbind / "$state" || exit 1
    exec chroot "$state" "$real" "$@"
' bwrap "$state" "$real" "$@"
