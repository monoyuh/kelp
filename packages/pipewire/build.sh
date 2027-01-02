#!/usr/bin/env bash
# pipewire — PipeWire 1.6 daemon, pipewire-pulse compatibility server, SPA
# plugins and pw-* tools. Kelp has no systemd/udev, so those integrations and
# every optional codec/device/desktop feature are disabled; ALSA, the core
# audio converters and the native protocol stay on. WirePlumber is built
# separately and acts as the session manager; session-managers=[] stops
# meson from trying to download/build the wireplumber subproject and omits
# autostart (startup is manual).
set -euo pipefail
source "$ROOT/scripts/lib.sh"

SRC="$WORK/src/pipewire-$PIPEWIRE_VERSION"
if [ ! -d "$SRC/.git" ] \
    || [ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)" != "$PIPEWIRE_COMMIT" ]; then
    rm -rf "$SRC"
    git clone --quiet --depth 1 --branch "$PIPEWIRE_VERSION" \
        https://github.com/PipeWire/pipewire.git "$SRC"
fi
[ "$(git -C "$SRC" rev-parse HEAD)" = "$PIPEWIRE_COMMIT" ] \
    || die "pipewire: tag $PIPEWIRE_VERSION does not match pinned commit $PIPEWIRE_COMMIT"

for tool in meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || die "pipewire: missing build tool $tool"
done

DEPS="$WORK/pipewire-deps"
stage_deps_prefix "$DEPS" alsa-lib dbus expat glib pcre2 libffi zlib

CROSS="$WORK/pipewire-cross.ini"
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

BUILDDIR="$WORK/build-pipewire"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --sysconfdir=/etc \
    --localstatedir=/var \
    --buildtype=release \
    --default-library=shared \
    -Ddocs=disabled \
    -Dman=disabled \
    -Dexamples=disabled \
    -Dtests=disabled \
    -Dtest=disabled \
    -Dgstreamer=disabled \
    -Dgstreamer-device-provider=disabled \
    -Dlibsystemd=disabled \
    -Dsystemd-system-service=disabled \
    -Dsystemd-user-service=disabled \
    -Dlogind=disabled \
    -Dselinux=disabled \
    -Dudev=disabled \
    -Dbluez5=disabled \
    -Djack=disabled \
    -Dpipewire-jack=disabled \
    -Djack-devel=false \
    -Dv4l2=disabled \
    -Dpipewire-v4l2=disabled \
    -Dlibcamera=disabled \
    -Dvideoconvert=disabled \
    -Dvideotestsrc=disabled \
    -Dvulkan=disabled \
    -Dsdl2=disabled \
    -Dffmpeg=disabled \
    -Dpw-cat=disabled \
    -Dpw-cat-ffmpeg=disabled \
    -Dsndfile=disabled \
    -Dlibmysofa=disabled \
    -Dlibpulse=disabled \
    -Droc=disabled \
    -Davahi=disabled \
    -Decho-cancel-webrtc=disabled \
    -Dlibusb=disabled \
    -Draop=disabled \
    -Dlv2=disabled \
    -Dx11=disabled \
    -Dx11-xfixes=disabled \
    -Dlibcanberra=disabled \
    -Dflatpak=disabled \
    -Dreadline=disabled \
    -Dgsettings=disabled \
    -Dgsettings-pulse-schema=disabled \
    -Dsession-managers=[] \
    -Dopus=disabled \
    -Dlibffado=disabled \
    -Dsnap=disabled \
    -Debur128=disabled \
    -Dfftw=disabled \
    -Donnxruntime=disabled \
    -Dpam-defaults-install=false \
    -Drlimits-install=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

# Drop systemd/udev/PAM integration, docs and man pages; keep /usr/share/pipewire.
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc" \
       "$STAGE/usr/lib/systemd" "$STAGE/etc/systemd" "$STAGE/usr/lib/udev" \
       "$STAGE/lib/udev" "$STAGE/etc/security" "$STAGE/usr/lib/pkgconfig/libpulse"*
rm -f "$STAGE"/usr/lib/*.la "$STAGE"/usr/lib/pipewire-0.3/*.la "$STAGE"/usr/lib/spa-0.2/*/*.la

find "$STAGE/usr/lib" -type f \( -name 'libpipewire-0.3.so.*' -o -path '*/spa-0.2/*/*.so' -o -path '*/pipewire-0.3/*.so' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for b in pipewire pipewire-pulse; do
    [ -x "$STAGE/usr/bin/$b" ] && "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/$b"
done

for f in usr/bin/pipewire usr/bin/pipewire-pulse \
         usr/lib/libpipewire-0.3.so.0 \
         usr/lib/pkgconfig/libpipewire-0.3.pc \
         usr/lib/pkgconfig/libspa-0.2.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "pipewire: missing $f" >&2; exit 1; }
done
find "$STAGE/usr/lib/spa-0.2" -name 'libspa-alsa.so' | grep -q . \
    || { echo "pipewire: ALSA SPA plugin missing" >&2; exit 1; }
echo "pipewire: staged $PIPEWIRE_VERSION"
