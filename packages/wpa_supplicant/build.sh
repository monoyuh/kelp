#!/usr/bin/env bash
# wpa_supplicant — Wi-Fi client daemon speaking nl80211, with WPA/WPA2/WPA3
# (SAE), WPS and WPA-Enterprise EAP methods. Built with libnl for nl80211,
# the legacy WEXT driver for old cards, and OpenSSL for SAE/EAP crypto.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "wpa_supplicant-$WPA_SUPPLICANT_VERSION.tar.gz" \
    "https://w1.fi/releases/wpa_supplicant-$WPA_SUPPLICANT_VERSION.tar.gz"
SRC="$(extract_source "wpa_supplicant-$WPA_SUPPLICANT_VERSION.tar.gz" "wpa_supplicant-$WPA_SUPPLICANT_VERSION")"

# Both dependencies are earlier entries in ALL_PACKAGES, so their staged trees
# already exist under $WORK/stage. Link against those exact files (never the
# build host's libraries) and tell the linker where to resolve their NEEDED
# entries, without baking build-tree RPATHs into the binary.
NL="$WORK/stage/libnl"
OSSL="$WORK/stage/openssl"
[ -f "$NL/usr/lib/libnl-3.so" ] && [ -f "$NL/usr/lib/libnl-genl-3.so" ] \
    || die "wpa_supplicant: libnl stage missing (build libnl first)"
[ -f "$OSSL/usr/lib/libssl.so" ] && [ -f "$OSSL/usr/lib/libcrypto.so" ] \
    || die "wpa_supplicant: openssl stage missing (build openssl first)"

cd "$SRC/wpa_supplicant"
cat > .config <<'EOF'
# nl80211 (modern cfg80211 drivers) and WEXT (older drivers)
CONFIG_DRIVER_NL80211=y
CONFIG_DRIVER_WEXT=y
CONFIG_LIBNL32=y
CONFIG_CTRL_IFACE=y
CONFIG_BACKEND=file
# WPA/WPA2/WPA3-Personal and Enterprise
CONFIG_IEEE8021X_EAPOL=y
CONFIG_EAP_MD5=y
CONFIG_EAP_MSCHAPV2=y
CONFIG_EAP_TLS=y
CONFIG_EAP_PEAP=y
CONFIG_EAP_TTLS=y
CONFIG_EAP_GTC=y
CONFIG_EAP_PWD=y
CONFIG_WPS=y
CONFIG_SAE=y
CONFIG_OWE=y
# 802.11n/ac/ax/be (HT/VHT/HE/EHT) capability advertisements
CONFIG_IEEE80211N=y
CONFIG_IEEE80211AC=y
CONFIG_IEEE80211AX=y
CONFIG_IEEE80211BE=y
# Diagnostics
CONFIG_DEBUG_FILE=y
CONFIG_DEBUG_SYSLOG=y
# Modern networks; TKIP-only networks are obsolete
CONFIG_NO_TKIP=y
# TLS backend
CONFIG_TLS=openssl
CONFIG_TLSV12=y
EOF

# LIBS must come from the environment: the Makefile appends -lssl/-lcrypto
# to it, which a command-line LIBS=... assignment would suppress.
LIBS="-L$NL/usr/lib -L$OSSL/usr/lib -Wl,-rpath-link,$NL/usr/lib -Wl,-rpath-link,$OSSL/usr/lib -lnl-3 -lnl-genl-3" \
make -j"$JOBS" \
    CC="$TARGET-gcc" \
    PKG_CONFIG=false \
    EXTRA_CFLAGS="-I$OSSL/usr/include" \
    LIBNL_INC="$NL/usr/include/libnl3" \
    BINDIR=/usr/sbin

make DESTDIR="$STAGE" BINDIR=/usr/sbin install
install -D -m 0644 "$ROOT/packages/wpa_supplicant/wpa_supplicant.conf.example" \
    "$STAGE/etc/wpa_supplicant/wpa_supplicant.conf.example"

for f in usr/sbin/wpa_supplicant usr/sbin/wpa_cli usr/sbin/wpa_passphrase; do
    "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/$f"
done
for f in usr/sbin/wpa_supplicant usr/sbin/wpa_cli usr/sbin/wpa_passphrase \
         etc/wpa_supplicant/wpa_supplicant.conf.example; do
    [ -e "$STAGE/$f" ] || { echo "wpa_supplicant: missing $f" >&2; exit 1; }
done
# Make sure the binary really links against libnl and OpenSSL.
if command -v readelf >/dev/null 2>&1; then
    needed="$(readelf -d "$STAGE/usr/sbin/wpa_supplicant" | grep NEEDED || true)"
    case "$needed" in *libnl-3.so*) ;; *) echo "wpa_supplicant: binary does not link libnl-3" >&2; exit 1;; esac
    case "$needed" in *libssl.so*) ;; *) echo "wpa_supplicant: binary does not link OpenSSL" >&2; exit 1;; esac
fi
echo "wpa_supplicant: staged $WPA_SUPPLICANT_VERSION"
