#!/usr/bin/env bash
# Flatpak — application sandboxing framework. Optional and not installed in
# the live ISO or default Kelp WM session. Built with system bwrap,
# xdg-dbus-proxy and fusermount3, seccomp, xauth and libzstd; dconf,
# malcontent, SELinux, Wayland security-context, systemd and the system
# helper are disabled. Tests, man pages and API docs are not built.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "flatpak-$FLATPAK_VERSION.tar.xz" \
    "https://github.com/flatpak/flatpak/releases/download/$FLATPAK_VERSION/flatpak-$FLATPAK_VERSION.tar.xz"
fetch_source "pyparsing-$PYPARSING_VERSION.tar.gz" \
    "https://files.pythonhosted.org/packages/source/p/pyparsing/pyparsing-$PYPARSING_VERSION.tar.gz"
SRC="$(extract_source "flatpak-$FLATPAK_VERSION.tar.xz" "flatpak-$FLATPAK_VERSION")"
PYSRC="$(extract_source "pyparsing-$PYPARSING_VERSION.tar.gz" "pyparsing-$PYPARSING_VERSION")"

for tool in meson ninja pkg-config python3 bison gdbus-codegen; do
    command -v "$tool" >/dev/null 2>&1 || die "flatpak: missing build tool $tool"
done

# Meson probes the configured system helper paths with --version when it
# thinks host binaries can run. Those paths exist on the installed target,
# not on the build host, so skip the probe and keep the configured paths.
if ! grep -q '^    if can_run_host_binaries$' "$SRC/meson.build"; then
    die "flatpak: system helper version probe not found"
fi
sed -i 's/^    if can_run_host_binaries$/    if false/' "$SRC/meson.build"

DEPS="$WORK/flatpak-deps"
stage_deps_prefix "$DEPS" \
    zlib libpng pcre2 libffi glib openssl gdk-pixbuf \
    xz zstd libarchive curl libxml2 libfyaml libxmlb appstream \
    libcap libseccomp libgpg-error libassuan gpgme libostree \
    json-glib xorgproto libXau fuse3

# Meson's custom target for flatpak-variants.gv runs the bundled Python
# variant-schema-compiler, which imports pyparsing. Supply the pinned module
# without touching the host Python environment.
export PYTHONPATH="$PYSRC${PYTHONPATH:+:$PYTHONPATH}"

CROSS="$WORK/flatpak-cross.ini"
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

BUILDDIR="$WORK/build-flatpak"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --sysconfdir=/etc \
    --buildtype=release \
    --default-library=shared \
    -Dsystem_bubblewrap=/usr/bin/bwrap \
    -Dsystem_dbus_proxy=/usr/bin/xdg-dbus-proxy \
    -Dsystem_fusermount=/usr/bin/fusermount3 \
    -Ddconf=disabled \
    -Dmalcontent=disabled \
    -Dselinux_module=disabled \
    -Dwayland_security_context=disabled \
    -Dsystem_helper=disabled \
    -Dsystemd=disabled \
    -Dtests=false \
    -Dinstalled_tests=false \
    -Dman=disabled \
    -Ddocbook_docs=disabled \
    -Dgir=disabled \
    -Dgtkdoc=disabled \
    -Dauto_sideloading=false \
    -Dgdm_env_file=false \
    -Dseccomp=enabled \
    -Dxauth=enabled \
    -Dlibzstd=enabled \
    -Dsandboxed_triggers=false \
    -Dprivileged_group=wheel
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" \
    "$STAGE/usr/share/gtk-doc" "$STAGE/usr/share/info" \
    "$STAGE/usr/share/locale"
rm -f "$STAGE"/usr/lib/*.la
# These optional helpers are Python scripts; Kelp does not ship python3.
rm -f "$STAGE/usr/bin/flatpak-bisect" "$STAGE/usr/bin/flatpak-coredumpctl"
for f in usr/bin/flatpak-bisect usr/bin/flatpak-coredumpctl; do
    [ ! -e "$STAGE/$f" ] || { echo "flatpak: $f was not removed" >&2; exit 1; }
done
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libflatpak.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/flatpak"
for tool in flatpak-validate-icon flatpak-oci-authenticator flatpak-portal \
            revokefs-fuse flatpak-session-helper; do
    f="$STAGE/usr/libexec/$tool"
    [ -x "$f" ] || { echo "flatpak: missing usr/libexec/$tool" >&2; exit 1; }
    "$TOOLCHAIN/bin/$TARGET-strip" "$f"
done
for f in usr/bin/flatpak \
         usr/lib/libflatpak.so.0 usr/include/flatpak/flatpak.h \
         usr/lib/pkgconfig/flatpak.pc \
         usr/libexec/flatpak-portal usr/libexec/flatpak-session-helper \
         usr/libexec/flatpak-validate-icon usr/libexec/flatpak-oci-authenticator \
         usr/libexec/revokefs-fuse etc/profile.d/flatpak.sh \
         usr/share/dbus-1/interfaces/org.freedesktop.Flatpak.xml \
         usr/share/dbus-1/services/org.freedesktop.Flatpak.service \
         usr/share/flatpak/triggers/gtk-icon-cache.trigger \
         usr/share/bash-completion/completions/flatpak; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "flatpak: missing $f" >&2; exit 1; }
done
echo "flatpak: staged $FLATPAK_VERSION"
