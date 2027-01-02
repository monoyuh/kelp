#!/usr/bin/env bash
# lua — Kelp only needs the Lua library + headers so WirePlumber can build its
# Lua scripting module. Build the static archive with -fPIC so it can be linked
# into a loadable module, and ship pkg-config names WirePlumber probes for
# (lua-5.5 first). The standalone interpreter/readline are intentionally not
# built.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "lua-$LUA_VERSION.tar.gz" \
    "https://www.lua.org/ftp/lua-$LUA_VERSION.tar.gz"
SRC="$(extract_source "lua-$LUA_VERSION.tar.gz" "lua-$LUA_VERSION")"

cd "$SRC"
make -C src clean >/dev/null 2>&1 || true
make -C src liblua.a \
    CC="$TARGET-gcc" \
    AR="$TARGET-ar rcu" \
    RANLIB="$TARGET-ranlib" \
    MYCFLAGS="-fPIC" \
    SYSCFLAGS="-DLUA_USE_LINUX -DLUA_USE_DLOPEN" \
    SYSLIBS="-ldl"

mkdir -p "$STAGE/usr/include" "$STAGE/usr/lib/pkgconfig"
cp -a src/lua.h src/luaconf.h src/lualib.h src/lauxlib.h src/lua.hpp \
    "$STAGE/usr/include/"
cp -a src/liblua.a "$STAGE/usr/lib/liblua.a"

for pc in lua-5.5 lua5.5 lua; do
    cat > "$STAGE/usr/lib/pkgconfig/$pc.pc" <<EOF_PC
prefix=/usr
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include
Name: Lua
Description: Lua scripting language library
Version: $LUA_VERSION
Libs: -L\${libdir} -llua -lm -ldl
Cflags: -I\${includedir}
EOF_PC
done

for f in usr/lib/liblua.a usr/include/lua.h usr/include/lauxlib.h \
         usr/lib/pkgconfig/lua-5.5.pc; do
    [ -e "$STAGE/$f" ] || { echo "lua: missing $f" >&2; exit 1; }
done
echo "lua: staged $LUA_VERSION"
