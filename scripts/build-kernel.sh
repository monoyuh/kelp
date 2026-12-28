#!/usr/bin/env bash
# Peregrine Linux — cross-build the Linux kernel and its modules with the
# Peregrine toolchain, writing the image to build/kernel/.
#
# Output:
#   build/kernel/vmlinuz-linux          bzImage
#   build/kernel/kernelrelease          `make kernelrelease`
#   build/kernel/modules/lib/modules/…  stripped, ready to package
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_toolchain

fetch_source "linux-$LINUX_VERSION.tar.xz" \
    "https://cdn.kernel.org/pub/linux/kernel/v${LINUX_VERSION%%.*}.x/linux-$LINUX_VERSION.tar.xz"
SRC="$(extract_source "linux-$LINUX_VERSION.tar.xz" "linux-$LINUX_VERSION")"

mkdir -p "$KERNEL_OUT"

if [ "${REBUILD_KERNEL:-0}" = "1" ] || [ ! -f "$KERNEL_OUT/vmlinuz-linux" ]; then
    config_hash=$(cat "$ROOT/config/kernel/gen-config.sh" | sha256sum | awk '{print $1}')
    stamp="$SRC/.peregrine-config-hash"
    if [ ! -f "$SRC/.config" ] || [ ! -f "$stamp" ] || [ "$(cat "$stamp")" != "$config_hash" ]; then
        log "Generating kernel configuration"
        bash "$ROOT/config/kernel/gen-config.sh" "$SRC" "$SRC/.config"
        printf '%s\n' "$config_hash" > "$stamp"
    fi

    # The compressed boot stub and the EFI stub rebuild KBUILD_CFLAGS from
    # scratch, so they would inherit our compiler's x86-64-v3 default. Boot
    # code runs before the kernel knows about AVX; pin those stubs to plain
    # x86-64 and GCC 16's C23 default back to gnu11. (The main kernel gets
    # -march=x86-64 from arch/x86/Makefile already.)
    for makefile in drivers/firmware/efi/libstub/Makefile \
                    arch/x86/boot/compressed/Makefile; do
        marker='# peregrine: generic x86-64 boot code'
        if ! grep -q "$marker" "$SRC/$makefile"; then
            printf '\n%s\nKBUILD_CFLAGS += -march=x86-64 -mtune=generic -mno-avx -mno-avx2 -std=gnu11\n' \
                "$marker" >> "$SRC/$makefile"
        fi
    done
    # Some OpenSSL 3 builds ship no ENGINE symbols; we never use PKCS#11 keys.
    if grep -q 'pkcs11:", 7' "$SRC/certs/extract-cert.c" 2>/dev/null; then
        sed -i 's/} else if (!strncmp(cert_src, "pkcs11:", 7)) {/} else if (0) {/' \
            "$SRC/certs/extract-cert.c"
    fi

    log "Building Linux $LINUX_VERSION (this takes a few minutes)"
    make -C "$SRC" -j"$JOBS" ARCH=x86_64 \
        CC="$TOOLCHAIN/bin/$TARGET-gcc" \
        LD="$TOOLCHAIN/bin/$TARGET-ld" \
        AR="$TOOLCHAIN/bin/$TARGET-ar" \
        NM="$TOOLCHAIN/bin/$TARGET-nm" \
        OBJCOPY="$TOOLCHAIN/bin/$TARGET-objcopy" \
        OBJDUMP="$TOOLCHAIN/bin/$TARGET-objdump" \
        STRIP="$TOOLCHAIN/bin/$TARGET-strip" \
        HOSTCC=gcc HOSTLD=ld HOSTAR=ar \
        HOSTCFLAGS="-std=gnu11 -O2" \
        KCFLAGS="-std=gnu11 -Wno-error" \
        KCPPFLAGS="" \
        bzImage modules

    log "Installing kernel modules"
    rm -rf "$KERNEL_OUT/modules"
    make -C "$SRC" ARCH=x86_64 \
        CC="$TOOLCHAIN/bin/$TARGET-gcc" \
        INSTALL_MOD_PATH="$KERNEL_OUT/modules" \
        INSTALL_MOD_STRIP=1 \
        DEPMOD=depmod \
        modules_install >/dev/null

    cp "$SRC/arch/x86/boot/bzImage" "$KERNEL_OUT/vmlinuz-linux"
    make -C "$SRC" -s ARCH=x86_64 kernelrelease > "$KERNEL_OUT/kernelrelease"
fi

log "Kernel ready: $KERNEL_OUT/vmlinuz-linux ($(du -h "$KERNEL_OUT/vmlinuz-linux" | cut -f1)), release $(cat "$KERNEL_OUT/kernelrelease")"
