#!/usr/bin/env bash
# wireplumber — PipeWire's session manager. Uses the Kelp Lua package via
# pkg-config (lua-5.5) instead of a Meson subproject; systemd/elogind and
# tests/docs/introspection are off. The Lua configuration under
# /usr/share/wireplumber is required at runtime and is kept.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

SRC="$WORK/src/wireplumber-$WIREPLUMBER_VERSION"
if [ ! -d "$SRC/.git" ] \
    || [ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)" != "$WIREPLUMBER_COMMIT" ]; then
    rm -rf "$SRC"
    git clone --quiet --depth 1 --branch "$WIREPLUMBER_VERSION" \
        https://github.com/PipeWire/wireplumber.git "$SRC"
fi
[ "$(git -C "$SRC" rev-parse HEAD)" = "$WIREPLUMBER_COMMIT" ] \
    || die "wireplumber: tag $WIREPLUMBER_VERSION does not match pinned commit $WIREPLUMBER_COMMIT"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "wireplumber: missing build tool $tool"
done

DEPS="$WORK/wireplumber-deps"
stage_deps_prefix "$DEPS" \
    pipewire alsa-lib dbus expat glib pcre2 libffi zlib lua

CROSS="$WORK/wireplumber-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
ar = '$TARGET-ar'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-I$DEPS/usr/include']
c_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']

[properties]
sys_root = '$DEPS'

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-wireplumber"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --sysconfdir=/etc \
    --buildtype=release \
    --default-library=shared \
    -Dsystem-lua=true \
    -Dsystem-lua-version=5.5 \
    -Dintrospection=disabled \
    -Ddoc=disabled \
    -Dsystemd=disabled \
    -Delogind=disabled \
    -Dsystemd-system-service=false \
    -Dsystemd-user-service=false \
    -Dtests=false \
    -Ddbus-tests=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" \
       "$STAGE/usr/lib/systemd" "$STAGE/etc/systemd"
rm -f "$STAGE"/usr/lib/*.la "$STAGE"/usr/lib/wireplumber-*/*.la

find "$STAGE/usr/lib" -type f \( -name 'libwireplumber-*.so.*' -o -path '*/wireplumber-*/libwireplumber-module-*.so' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for b in wireplumber wpctl wpexec; do
    [ -x "$STAGE/usr/bin/$b" ] && "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/$b"
done

for f in usr/bin/wireplumber usr/bin/wpctl \
         usr/lib/pkgconfig/wireplumber-0.5.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "wireplumber: missing $f" >&2; exit 1; }
done
find "$STAGE/usr/lib" -name 'libwireplumber-module-lua-scripting.so' | grep -q . \
    || { echo "wireplumber: Lua scripting module missing" >&2; exit 1; }
[ -d "$STAGE/usr/share/wireplumber" ] \
    || { echo "wireplumber: runtime config/share missing" >&2; exit 1; }
echo "wireplumber: staged $WIREPLUMBER_VERSION"
