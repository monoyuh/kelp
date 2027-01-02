#!/usr/bin/env bash
# iniparser — tiny INI parser used by cava's configuration code. Built as a
# shared library via CMake. Upstream only installs iniparser.pc while cava's
# autotools check asks for libiniparser, so ship an alias pkg-config file.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "iniparser-$INIPARSER_VERSION.tar.gz" \
    "https://github.com/ndevilla/iniparser/archive/refs/tags/v$INIPARSER_VERSION.tar.gz"
SRC="$(extract_source "iniparser-$INIPARSER_VERSION.tar.gz" "iniparser-$INIPARSER_VERSION")"

for tool in cmake ninja; do
    command -v "$tool" >/dev/null 2>&1 || die "iniparser: missing build tool $tool"
done

TOOLCHAIN_FILE="$WORK/iniparser-toolchain.cmake"
cat > "$TOOLCHAIN_FILE" <<EOF_CMAKE
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_C_COMPILER $TARGET-gcc)
set(CMAKE_AR $TARGET-ar)
set(CMAKE_RANLIB $TARGET-ranlib)
set(CMAKE_STRIP $TOOLCHAIN/bin/$TARGET-strip)
EOF_CMAKE

BUILDDIR="$WORK/build-iniparser"
rm -rf "$BUILDDIR"
cmake -S "$SRC" -B "$BUILDDIR" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_FILE" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_C_FLAGS="-std=gnu17" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DBUILD_SHARED_LIBS=ON \
    -DBUILD_STATIC_LIBS=OFF \
    -DBUILD_EXAMPLES=OFF \
    -DBUILD_DOCS=OFF \
    -DBUILD_TESTING=OFF
cmake --build "$BUILDDIR"
DESTDIR="$STAGE" cmake --install "$BUILDDIR"

# cava's PKG_CHECK_MODULES uses the libiniparser name.
if [ -f "$STAGE/usr/lib/pkgconfig/iniparser.pc" ]; then
    cp -a "$STAGE/usr/lib/pkgconfig/iniparser.pc" \
        "$STAGE/usr/lib/pkgconfig/libiniparser.pc"
else
    cat > "$STAGE/usr/lib/pkgconfig/libiniparser.pc" <<'EOF_PC'
prefix=/usr
exec_prefix=${prefix}
libdir=${exec_prefix}/lib
includedir=${prefix}/include
Name: libiniparser
Description: Standalone INI file parser
Version: 4.3.2
Libs: -L${libdir} -liniparser
Cflags: -I${includedir}/iniparser
EOF_PC
fi

rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libiniparser.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libiniparser.so usr/include/iniparser/iniparser.h \
         usr/lib/pkgconfig/libiniparser.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "iniparser: missing $f" >&2; exit 1; }
done
echo "iniparser: staged $INIPARSER_VERSION"
