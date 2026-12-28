#!/usr/bin/env bash
# limine — bootloader host tool and boot images.
#
# The upstream limine-binary tarball ships limine.c (the host installer
# tool) plus the prebuilt BIOS/UEFI stage images. We compile the host tool
# with our own toolchain so it runs on the installed glibc and ship the boot
# files under /usr/share/limine for build-iso.sh and peregrine-install.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "limine-binary.tar.gz" \
    "https://github.com/limine-bootloader/limine/releases/download/v$LIMINE_VERSION/limine-binary.tar.gz"
SRC="$(extract_source "limine-binary.tar.gz" "limine-binary")"
cd "$SRC"

make CC="$TARGET-gcc" CFLAGS="-O2 -pipe" limine
install -D -m 0755 limine "$STAGE/usr/bin/limine"
mkdir -p "$STAGE/usr/share/limine"
for f in BOOTX64.EFI limine-bios.sys limine-bios-cd.bin limine-uefi-cd.bin; do
    install -m 0644 "$f" "$STAGE/usr/share/limine/$f"
done
echo "limine: staged Limine $LIMINE_VERSION"
