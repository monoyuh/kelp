#!/usr/bin/env bash
# glxcheck — tiny local GLX smoke-test client built against the staged
# Mesa/libX11 stack. Kept deliberately small so the live/installed tests can
# prove that GLX actually creates a context and renders, not merely that
# Xorg loaded its GLX module.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

DEPS_PKGS=(zlib zstd expat xorgproto xtrans libXau libXdmcp xcb-proto libxcb
    libX11 libXext libXfixes libXxf86vm libxshmfence libdrm libelf mesa)
DEPS="$WORK/glxcheck-deps"
stage_deps_prefix "$DEPS" "${DEPS_PKGS[@]}"

[ -f "$ROOT/packages/glxcheck/glxcheck.c" ] \
    || { echo "glxcheck: missing source" >&2; exit 1; }
GL_LIB=""
for candidate in "$DEPS/usr/lib/libGL.so" "$DEPS/usr/lib/libGL.so.1"; do
    if [ -e "$candidate" ]; then
        GL_LIB="$candidate"
        break
    fi
done
[ -n "$GL_LIB" ] \
    || { echo "glxcheck: staged Mesa is missing libGL.so/libGL.so.1" >&2; exit 1; }

mkdir -p "$WORK/build-glxcheck"
# Compile as C, then link with g++: staged Mesa's Gallium DRI pulls
# libstdc++/libgcc_s from the cross toolchain, and the C++ driver ensures they
# are found and linked without compiling the C source as C++.
"$TOOLCHAIN/bin/$TARGET-gcc" $CFLAGS \
    -I"$DEPS/usr/include" \
    -c "$ROOT/packages/glxcheck/glxcheck.c" \
    -o "$WORK/build-glxcheck/glxcheck.o"
"$TOOLCHAIN/bin/$TARGET-g++" \
    "$WORK/build-glxcheck/glxcheck.o" \
    -o "$WORK/build-glxcheck/glxcheck" \
    -L"$DEPS/usr/lib" $LDFLAGS \
    -Wl,-rpath-link,"$DEPS/usr/lib" \
    "$GL_LIB" -lX11
install -D -m 0755 "$WORK/build-glxcheck/glxcheck" \
    "$STAGE/usr/bin/glxcheck"
"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/bin/glxcheck"
[ -x "$STAGE/usr/bin/glxcheck" ] \
    || { echo "glxcheck: missing binary" >&2; exit 1; }
echo "glxcheck: staged"
