#!/usr/bin/env bash
# icewm — lightweight X11 window manager for the 0.6 desktop.
# Built with the imlib2 image backend (XPM enabled), XFT/Xinerama/Xrandr,
# no session management (no display manager), no i18n/fribidi/gtk/rsvg and
# no sound. Uses the upstream CMake build because the release tarball does
# not ship the autotools-generated configure script.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "icewm-$ICEWM_VERSION.tar.lz" \
    "https://github.com/ice-wm/icewm/releases/download/$ICEWM_VERSION/icewm-$ICEWM_VERSION.tar.lz"
command -v lzip >/dev/null 2>&1 || die "icewm: lzip is required to unpack the release tarball"
for tool in cmake ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "icewm: missing build tool $tool"
done
if [ ! -d "$WORK/src/icewm-$ICEWM_VERSION" ]; then
    mkdir -p "$WORK/src"
    lzip -dc "$SOURCES/icewm-$ICEWM_VERSION.tar.lz" | tar -xf - -C "$WORK/src"
fi
SRC="$WORK/src/icewm-$ICEWM_VERSION"

DEPS_PKGS=(zlib xorgproto xtrans libXau libXdmcp xcb-proto libxcb expat libpng
    freetype fontconfig libX11 libXext libXrender libXfixes libXcursor
    libXrandr libXinerama libXcomposite libXdamage libXi libICE libSM libXpm
    libXft libfontenc harfbuzz imlib2 libXt libXmu libxkbfile)
DEPS="$WORK/icewm-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

CROSS="$WORK/icewm-cross.cmake"
cat > "$CROSS" <<EOF_CMAKE
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_C_COMPILER "$TARGET-gcc")
set(CMAKE_CXX_COMPILER "$TARGET-g++")
set(CMAKE_AR "$TARGET-ar" CACHE FILEPATH "")
set(CMAKE_RANLIB "$TARGET-ranlib" CACHE FILEPATH "")
set(CMAKE_STRIP "$TOOLCHAIN/bin/$TARGET-strip" CACHE FILEPATH "")
set(CMAKE_C_FLAGS_INIT "-I$DEPS/usr/include")
set(CMAKE_CXX_FLAGS_INIT "-I$DEPS/usr/include")
set(CMAKE_EXE_LINKER_FLAGS_INIT "-L$DEPS/usr/lib -Wl,-rpath-link,$DEPS/usr/lib")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "-L$DEPS/usr/lib -Wl,-rpath-link,$DEPS/usr/lib")
EOF_CMAKE

BUILDDIR="$WORK/build-icewm"
rm -rf "$BUILDDIR"
cmake -S "$SRC" -B "$BUILDDIR" \
    -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$CROSS" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS="$CFLAGS -I$DEPS/usr/include" \
    -DCMAKE_CXX_FLAGS="$CXXFLAGS -I$DEPS/usr/include" \
    -DCMAKE_EXE_LINKER_FLAGS="$LDFLAGS" \
    -DCMAKE_SHARED_LINKER_FLAGS="$LDFLAGS" \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -Dx11_LIBDIR="$DEPS/usr/lib" \
    -DBINDIR=/usr/bin \
    -DDATADIR=/usr/share \
    -DLIBDIR=/usr/share/icewm \
    -DCFGDIR=/etc/icewm \
    -DDOCDIR=/usr/share/doc/icewm \
    -DICEHELPIDX=/usr/share/doc/icewm/icewm.html \
    -DMANDIR=/usr/share/man \
    -DXTERMCMD=underterm \
    -DBUILD_TESTING=OFF \
    -DSKIP_TRANSLATIONS=ON \
    -DENABLE_NLS=OFF \
    -DCONFIG_I18N=OFF \
    -DCONFIG_SESSION=OFF \
    -DCONFIG_FDO_MENUS=OFF \
    -DCONFIG_FRIBIDI=OFF \
    -DHAVE_XRES=OFF \
    -DCONFIG_IMLIB2=ON \
    -DCONFIG_XPM=ON \
    -DCONFIG_LIBPNG=OFF \
    -DCONFIG_LIBJPEG=OFF \
    -DCONFIG_GDK_PIXBUF_XLIB=OFF \
    -DCONFIG_LIBRSVG=OFF \
    -DCONFIG_NANOSVG=OFF \
    -DCONFIG_SHAPE=ON \
    -DCONFIG_XRANDR=ON \
    -DXINERAMA=ON \
    -DCONFIG_XFREETYPE=ON \
    -DCONFIG_COREFONTS=OFF \
    -DICESOUND=NONE
cmake --build "$BUILDDIR" --parallel "$JOBS"
DESTDIR="$STAGE" cmake --install "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/locale"
# Kelp ships only IceWM's fallback default theme; the live desktop selects
# KelpAurora (installed by kelp-desktop). The other upstream colour themes
# (NanoBlue, CrystalBlue, Helix, Infadel2, icedesert, metal2, motif, win95)
# are ~1 MB of unused artwork.
for theme in "$STAGE/usr/share/icewm/themes"/*; do
    [ -d "$theme" ] || continue
    [ "${theme##*/}" = "default" ] || rm -rf "$theme"
done
for f in "$STAGE"/usr/bin/icewm*; do
    [ -f "$f" ] || continue
    # Some helpers (icewm-menu-xrandr, icewm-set-gnomewm) are shell scripts.
    if [ "$(dd if="$f" bs=4 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ]; then
        "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$f"
    fi
done
[ -x "$STAGE/usr/bin/icewm" ] || { echo "icewm: missing icewm binary" >&2; exit 1; }
[ -x "$STAGE/usr/bin/icewm-session" ] || { echo "icewm: missing icewm-session binary" >&2; exit 1; }
[ -d "$STAGE/usr/share/icewm" ] || { echo "icewm: missing /usr/share/icewm data" >&2; exit 1; }
echo "icewm: staged $ICEWM_VERSION"
