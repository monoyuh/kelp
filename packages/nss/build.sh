#!/usr/bin/env bash
# nss — Network Security Services (libnss3, libnssutil3, libsmime3, libssl3,
# libsoftokn3, libfreebl3, libnssckbi and the certutil tool set). Built with
# NSS's gyp+ninja build.sh against the staged NSPR/SQLite/zlib prefixes and
# system SQLite. Requires a host `gyp` (apt: gyp) on the build machine.
# Cross caveat: NSS's build.sh only special-cases Android/iOS/macOS cross
# builds, so here we keep target_arch=x64 (same as host) and pass the cross
# compiler via CC/CXX/CCC/AR/RANLIB. Signing libraries would run the freshly
# built target shlibsign on the host, so -Dsign_libs=0 is passed; FIPS is
# disabled by default and needs no .chk files.
# Enabled in ALL_PACKAGES for the Firefox/GTK3 stack.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "nss-$NSS_VERSION.tar.gz" \
    "https://archive.mozilla.org/pub/security/nss/releases/NSS_${NSS_VERSION//./_}_RTM/src/nss-$NSS_VERSION.tar.gz"
SRC="$(extract_source "nss-$NSS_VERSION.tar.gz" "nss-$NSS_VERSION")/nss"

for tool in gyp ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "nss: missing build tool $tool"
done
DEPS="$WORK/nss-deps"
stage_deps_prefix "$DEPS" zlib nspr sqlite

DIST="$WORK/nss-dist"
rm -rf "$DIST"
cd "$SRC"
export CC="$TARGET-gcc" CCC="$TARGET-g++" CXX="$TARGET-g++"
export AR="$TARGET-ar" RANLIB="$TARGET-ranlib" LD="$TARGET-ld"
export STRIP="$TOOLCHAIN/bin/$TARGET-strip"
export CFLAGS="$CFLAGS -I$DEPS/usr/include"
export CXXFLAGS="$CXXFLAGS -I$DEPS/usr/include"
export LDFLAGS="$LDFLAGS -L$DEPS/usr/lib -Wl,-rpath-link,$DEPS/usr/lib"
bash build.sh --opt --disable-tests --system-sqlite --python=python3 \
    -Dsign_libs=0 -Ddisable_werror=1 \
    --with-nspr="$DEPS/usr/include/nspr:$DEPS/usr/lib" \
    --dist="$DIST"

OBJ="$DIST/Release"
[ -d "$OBJ/lib" ] || { echo "nss: build did not produce $OBJ/lib" >&2; exit 1; }
install -d "$STAGE/usr/lib" "$STAGE/usr/bin" "$STAGE/usr/include/nss" \
    "$STAGE/usr/lib/pkgconfig"
cp -a "$OBJ"/lib/lib*.so* "$STAGE/usr/lib/"
# NSS also emits *.so.TOC linker side files in dist/Release/lib; they are not
# shared objects and must not be shipped or passed to strip.
rm -f "$STAGE"/usr/lib/*.TOC
# Copy the whole public header tree: besides top-level NSS headers, NSS
# exports its public mozpkix headers under include/nss/mozpkix/.
cp -a "$DIST/public/nss/." "$STAGE/usr/include/nss/"
for bin in "$OBJ"/bin/*; do
    [ -f "$bin" ] || continue
    install -m 0755 "$bin" "$STAGE/usr/bin/"
done
# build.sh writes the uninstalled dist path into nss.pc and nss-config;
# rewrite them to the staged /usr locations.
if [ -f "$OBJ/lib/pkgconfig/nss.pc" ]; then
    sed -e "s|$OBJ|/usr|g" -e "s|$DIST/public/nss|/usr/include/nss|g" \
        "$OBJ/lib/pkgconfig/nss.pc" > "$STAGE/usr/lib/pkgconfig/nss.pc"
fi
if [ -f "$STAGE/usr/bin/nss-config" ]; then
    sed -i -e "s|$OBJ|/usr|g" -e "s|$DIST/public/nss|/usr/include/nss|g" \
        "$STAGE/usr/bin/nss-config"
fi
rm -f "$STAGE"/usr/lib/lib*.a "$STAGE/usr/bin/nss-config" \
    "$STAGE/usr/bin/shlibsign"
for f in "$STAGE"/usr/lib/lib*.so*; do
    if [ -f "$f" ] && [ ! -L "$f" ]; then
        "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$f"
    fi
done
for bin in certutil pk12util; do
    [ -x "$STAGE/usr/bin/$bin" ] \
        || { echo "nss: missing $bin" >&2; exit 1; }
    "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/$bin"
done
for f in usr/lib/libnss3.so usr/lib/libssl3.so usr/lib/libsmime3.so \
         usr/lib/libnssutil3.so usr/lib/libsoftokn3.so \
         usr/lib/libfreeblpriv3.so usr/lib/libfreebl3.so \
         usr/include/nss/nss.h usr/include/nss/ssl.h \
         usr/lib/pkgconfig/nss.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "nss: missing $f" >&2; exit 1; }
done
echo "nss: staged $NSS_VERSION"
