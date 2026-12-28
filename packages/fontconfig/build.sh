#!/usr/bin/env bash
# fontconfig — font discovery library, default /etc/fonts configuration and
# fc-list/fc-match/fc-cache tools. Staged for the 0.6 X11 stack; no fonts are
# shipped here (the font package installs under /usr/share/fonts).
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "fontconfig-$FONTCONFIG_VERSION.tar.xz" \
    "https://www.freedesktop.org/software/fontconfig/release/fontconfig-$FONTCONFIG_VERSION.tar.xz"
SRC="$(extract_source "fontconfig-$FONTCONFIG_VERSION.tar.xz" "fontconfig-$FONTCONFIG_VERSION")"
cd "$SRC"

for dep in expat freetype; do
    [ -d "$WORK/stage/$dep/usr" ] \
        || die "fontconfig: $WORK/stage/$dep missing (build $dep first)"
done
DEPS="$WORK/fontconfig-deps"
rm -rf "$DEPS"
mkdir -p "$DEPS"
for dep in expat freetype; do cp -a "$WORK/stage/$dep/." "$DEPS/"; done

export PKG_CONFIG_LIBDIR="$DEPS/usr/lib/pkgconfig:$DEPS/usr/share/pkgconfig"
export PKG_CONFIG_PATH=""
export PKG_CONFIG_SYSROOT_DIR="$DEPS"
export CPPFLAGS="${CPPFLAGS:-} -I$DEPS/usr/include"
export LDFLAGS="${LDFLAGS:-} -L$DEPS/usr/lib -Wl,-rpath-link,$DEPS/usr/lib"

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --sysconfdir=/etc \
    --localstatedir=/var \
    --disable-static \
    --disable-docs \
    --disable-docbook \
    --disable-nls \
    --disable-cache-build \
    --with-expat="$DEPS/usr" \
    --with-expat-includes="$DEPS/usr/include" \
    --with-expat-lib="$DEPS/usr/lib"
make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libfontconfig.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for tool in fc-cache fc-list fc-match; do
    [ -x "$STAGE/usr/bin/$tool" ] || { echo "fontconfig: missing $tool" >&2; exit 1; }
    "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/$tool"
done
for f in usr/lib/libfontconfig.so.1 usr/include/fontconfig/fontconfig.h \
         usr/lib/pkgconfig/fontconfig.pc etc/fonts/fonts.conf; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "fontconfig: missing $f" >&2; exit 1; }
done
# Drop transitive .la files and docs/bin leftovers with no runtime use.
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/bin" -maxdepth 1 -type f -name 'fc-*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
echo "fontconfig: staged $FONTCONFIG_VERSION"
