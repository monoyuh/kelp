#!/usr/bin/env bash
# AppStream — software metadata library and appstreamcli used by Flatpak.
# The compose library, GObject introspection, Vala/Qt bindings, docs, man
# pages, tests, translations, systemd/APT integration, stemming and bash
# completion are disabled. Cross builds normally try to run a native
# appstreamcli and gettext's itstool helper, so data/meson.build is replaced
# with plain installs of the ITS files, config template and CLI metainfo.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "AppStream-$APPSTREAM_VERSION.tar.xz" \
    "https://www.freedesktop.org/software/appstream/releases/AppStream-$APPSTREAM_VERSION.tar.xz"
SRC="$(extract_source "AppStream-$APPSTREAM_VERSION.tar.xz" "AppStream-$APPSTREAM_VERSION")"

for tool in meson ninja pkg-config gperf; do
    command -v "$tool" >/dev/null 2>&1 || die "appstream: missing build tool $tool"
done
DEPS="$WORK/appstream-deps"
stage_deps_prefix "$DEPS" \
    zlib pcre2 libffi glib xz zstd libxml2 curl openssl libfyaml libxmlb

# Keep only the library, CLI, data and contrib directories. The removed
# directories need compose-only deps, gettext-native helpers or build tools.
sed -i \
    -e "/^subdir('compose\\/')$/d" \
    -e "/^subdir('po\\/')$/d" \
    -e "/^subdir('docs\\/')$/d" \
    -e "/^subdir('tests\\/')$/d" \
    -e "/^subdir('qt\\/')$/d" \
    "$SRC/meson.build"

cat > "$SRC/data/meson.build" <<'EOF_MESON'
# Kelp: install the static data files directly. Upstream runs a native
# appstreamcli and i18n.itstool_join here, which is unavailable in cross
# builds and unnecessary for the untranslated CLI metainfo.
metainfo_dir = join_paths(get_option('datadir'), 'metainfo')

install_data('its/metainfo.its',
             install_dir: join_paths(get_option('datadir'), 'gettext', 'its'))
install_data('its/metainfo.loc',
             install_dir: join_paths(get_option('datadir'), 'gettext', 'its'))
install_data('appstream.conf',
             install_dir: as_data_installdir)
install_data('org.freedesktop.appstream.cli.metainfo.xml',
             install_dir: metainfo_dir)
EOF_MESON

CROSS="$WORK/appstream-cross.ini"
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

BUILDDIR="$WORK/build-appstream"
rm -rf "$BUILDDIR"
meson setup "$BUILDDIR" "$SRC" \
    --cross-file "$CROSS" \
    --prefix=/usr \
    --libdir=lib \
    --buildtype=release \
    --default-library=shared \
    -Dstemming=false \
    -Dsystemd=false \
    -Ddisplay-detection=none \
    -Dgir=false \
    -Dvapi=false \
    -Dqt=false \
    -Dcompose=false \
    -Dbash-completion=false \
    -Dapt-support=false \
    -Ddocs=false \
    -Dapidocs=false \
    -Dinstall-docs=false \
    -Dman=false \
    -Dblake3-support=false \
    -Dzstd-support=true \
    -Dtools=true
ninja -C "$BUILDDIR"
DESTDIR="$STAGE" meson install --no-rebuild -C "$BUILDDIR"

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libappstream.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/appstreamcli"
for f in usr/lib/libappstream.so.5 usr/include/appstream/appstream.h \
         usr/lib/pkgconfig/appstream.pc usr/bin/appstreamcli \
         usr/share/appstream/appstream.conf \
         usr/share/gettext/its/metainfo.its \
         usr/share/metainfo/org.freedesktop.appstream.cli.metainfo.xml; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "appstream: missing $f" >&2; exit 1; }
done
echo "appstream: staged $APPSTREAM_VERSION"
