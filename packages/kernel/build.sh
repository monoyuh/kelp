#!/usr/bin/env bash
# kernel — bzImage, System.map and stripped modules built by build-kernel.sh.
set -euo pipefail

[ -f "$KERNEL_OUT/vmlinuz-linux" ] || { echo "kernel: $KERNEL_OUT/vmlinuz-linux missing" >&2; exit 1; }
release="$(cat "$KERNEL_OUT/kernelrelease")"
[ -n "$release" ] || { echo "kernel: empty kernelrelease" >&2; exit 1; }

install -D -m 0644 "$KERNEL_OUT/vmlinuz-linux" "$STAGE/boot/vmlinuz-linux"
mkdir -p "$STAGE/usr/lib/modules" "$STAGE/lib/modules"
cp -a "$KERNEL_OUT/modules/lib/modules/$release" "$STAGE/usr/lib/modules/$release"
# modules_install creates host-absolute build/source links into the build
# tree; they are useless (and dangling) on the installed system.
rm -f "$STAGE/usr/lib/modules/$release/build" \
    "$STAGE/usr/lib/modules/$release/source"
# Traditional FHS lookup path used by modprobe: /lib/modules/<release>.
ln -sfn "../../usr/lib/modules/$release" "$STAGE/lib/modules/$release"
echo "kernel: staged $release ($(du -sh "$STAGE" | cut -f1))"
