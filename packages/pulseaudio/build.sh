#!/usr/bin/env bash
# pulseaudio — PulseAudio 17 sound server, libpulse and modules. Kelp has no
# udev/systemd, so device hotplug and system integration are disabled; the
# server talks to ALSA directly and is started per user with `pulseaudio
# --start`. The shipped default.pa loads an explicit ALSA card instead of
# module-udev-detect.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "pulseaudio-$PULSEAUDIO_VERSION.tar.xz" \
    "https://freedesktop.org/software/pulseaudio/releases/pulseaudio-$PULSEAUDIO_VERSION.tar.xz"
SRC="$(extract_source "pulseaudio-$PULSEAUDIO_VERSION.tar.xz" "pulseaudio-$PULSEAUDIO_VERSION")"

for tool in meson ninja pkg-config m4; do
    command -v "$tool" >/dev/null 2>&1 || die "pulseaudio: missing build tool $tool"
done

DEPS="$WORK/pulseaudio-deps"
stage_deps_prefix "$DEPS" \
    alsa-lib dbus expat glib pcre2 libffi zlib libsndfile libltdl
# Meson's cc.find_library('ltdl') asks the cross compiler for the library;
# LIBRARY_PATH makes GCC search the staged dependency prefix.
export LIBRARY_PATH="$DEPS/usr/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"

CROSS="$WORK/pulseaudio-cross.ini"
cat > "$CROSS" <<EOF_INI
[binaries]
c = '$TARGET-gcc'
ar = '$TARGET-ar'
strip = '$TOOLCHAIN/bin/$TARGET-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-I$DEPS/usr/include', '-std=gnu17']
c_link_args = ['-L$DEPS/usr/lib', '-Wl,-rpath-link,$DEPS/usr/lib']

[properties]
sys_root = '$DEPS'

[host_machine]
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF_INI

BUILDDIR="$WORK/build-pulseaudio"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --sysconfdir=/etc \
    --localstatedir=/var \
    --buildtype=release \
    --default-library=shared \
    -Ddaemon=true \
    -Dclient=true \
    -Ddatabase=simple \
    -Dalsa=enabled \
    -Dglib=enabled \
    -Ddbus=enabled \
    -Dudev=disabled \
    -Dsystemd=disabled \
    -Delogind=disabled \
    -Dconsolekit=disabled \
    -Davahi=disabled \
    -Dbluez5=disabled \
    -Dbluez5-gstreamer=disabled \
    -Dbluez5-native-headset=false \
    -Dbluez5-ofono-headset=false \
    -Dgstreamer=disabled \
    -Djack=disabled \
    -Dopenssl=disabled \
    -Dorc=disabled \
    -Dsoxr=disabled \
    -Dspeex=disabled \
    -Dwebrtc-aec=disabled \
    -Dadrian-aec=true \
    -Dfftw=disabled \
    -Dasyncns=disabled \
    -Dlirc=disabled \
    -Doss-output=disabled \
    -Dtcpwrap=disabled \
    -Dvalgrind=disabled \
    -Dhal-compat=false \
    -Dx11=disabled \
    -Dgtk=disabled \
    -Dgsettings=disabled \
    -Dtests=false \
    -Dman=false \
    -Ddoxygen=false
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

# Kelp has no udev: do not rely on module-udev-detect. Load ALSA card 0
# explicitly (the .nofail guards let the daemon start on card-less CI/VMs).
install -d "$STAGE/etc/pulse"
cat > "$STAGE/etc/pulse/default.pa" <<'EOF_PA'
# Kelp Linux PulseAudio configuration (no udev/systemd).
# Used by the per-user PulseAudio started with `pulseaudio --start`.
.nofail

load-module module-device-restore
load-module module-stream-restore
load-module module-card-restore
load-module module-augment-properties

# Explicit ALSA card instead of module-udev-detect. Edit the device_id if
# the HDA/HDMI card ordering differs on your machine.
load-module module-alsa-card device_id="0"

load-module module-native-protocol-unix
load-module module-default-device-restore
load-module module-always-sink
load-module module-suspend-on-idle
load-module module-intended-roles
load-module module-position-event-sounds
load-module module-filter-heuristics
load-module module-filter-apply

.fail
EOF_PA

# Remove docs, man pages, cmake metadata, systemd/udev integration and .la.
rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc" \
       "$STAGE/usr/lib/cmake" "$STAGE/usr/lib/systemd" "$STAGE/etc/systemd" \
       "$STAGE/usr/lib/udev" "$STAGE/lib/udev"
rm -f "$STAGE"/usr/lib/*.la "$STAGE"/usr/lib/pulseaudio/*.la

find "$STAGE/usr/lib" -type f \( -name 'libpulse.so.*' -o -name 'libpulse-mainloop-glib.so.*' \) \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
find "$STAGE/usr/lib/pulseaudio" -maxdepth 1 -type f -name 'libpulsecommon-*.so' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
[ -x "$STAGE/usr/bin/pulseaudio" ] && "$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/pulseaudio"
for f in usr/bin/pulseaudio usr/lib/libpulse.so.0 \
         usr/lib/libpulse-simple.so.0 \
         usr/lib/pulseaudio/libpulsecommon-17.0.so \
         usr/lib/libpulse-mainloop-glib.so.0 \
         usr/lib/pkgconfig/libpulse.pc \
         usr/lib/pkgconfig/libpulse-simple.pc \
         usr/lib/pkgconfig/libpulse-mainloop-glib.pc \
         usr/share/pulseaudio/alsa-mixer/profile-sets/default.conf \
         etc/pulse/default.pa; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "pulseaudio: missing $f" >&2; exit 1; }
done
for mod in module-alsa-card module-native-protocol-unix \
           module-device-restore module-stream-restore module-card-restore \
           module-default-device-restore module-always-sink \
           module-suspend-on-idle module-augment-properties \
           module-intended-roles module-position-event-sounds \
           module-filter-heuristics module-filter-apply; do
    [ -f "$STAGE/usr/lib/pulseaudio/modules/$mod.so" ] \
        || { echo "pulseaudio: missing module $mod" >&2; exit 1; }
done
grep -q 'module-alsa-card.*device_id="0"' "$STAGE/etc/pulse/default.pa" \
    || { echo "pulseaudio: default.pa missing ALSA card 0" >&2; exit 1; }
echo "pulseaudio: staged $PULSEAUDIO_VERSION"
