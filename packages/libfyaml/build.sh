#!/usr/bin/env bash
# libfyaml — YAML 1.3 parser used by AppStream. Built with CMake and Ninja
# without tests (which would fetch libcheck), docs or optional libyaml
# compatibility; installs the shared library, public headers, pkg-config,
# CMake package files and the fy-tool helper with its fy-* symlinks.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libfyaml-$LIBFYAML_VERSION.tar.gz" \
    "https://github.com/pantoniou/libfyaml/releases/download/v$LIBFYAML_VERSION/libfyaml-$LIBFYAML_VERSION.tar.gz"
SRC="$(extract_source "libfyaml-$LIBFYAML_VERSION.tar.gz" "libfyaml-$LIBFYAML_VERSION")"

for tool in cmake ninja; do
    command -v "$tool" >/dev/null 2>&1 || die "libfyaml: missing build tool $tool"
done

DEPS="$WORK/libfyaml-deps"
rm -rf "$DEPS"; mkdir -p "$DEPS"

TOOLCHAIN_FILE="$WORK/libfyaml-toolchain.cmake"
cat > "$TOOLCHAIN_FILE" <<EOF_CMAKE
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_C_COMPILER $TARGET-gcc)
set(CMAKE_ASM_COMPILER $TARGET-gcc)
set(CMAKE_AR $TARGET-ar)
set(CMAKE_RANLIB $TARGET-ranlib)
set(CMAKE_STRIP $TOOLCHAIN/bin/$TARGET-strip)
set(CMAKE_FIND_ROOT_PATH $DEPS)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
EOF_CMAKE

BUILDDIR="$WORK/build-libfyaml"
rm -rf "$BUILDDIR"
cmake -S "$SRC" -B "$BUILDDIR" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_FILE" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DBUILD_SHARED_LIBS=ON \
    -DBUILD_TESTING=OFF \
    -DENABLE_LIBCLANG=OFF \
    -DCMAKE_DISABLE_FIND_PACKAGE_yaml=TRUE
cmake --build "$BUILDDIR" -j "$JOBS"
DESTDIR="$STAGE" cmake --install "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man"
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libfyaml.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/fy-tool"
for f in usr/lib/libfyaml.so.0 usr/include/libfyaml.h \
         usr/include/libfyaml/libfyaml-core.h usr/lib/pkgconfig/libfyaml.pc \
         usr/bin/fy-tool usr/bin/fy-dump; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libfyaml: missing $f" >&2; exit 1; }
done
echo "libfyaml: staged $LIBFYAML_VERSION"
