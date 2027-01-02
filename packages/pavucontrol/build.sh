#!/usr/bin/env bash
# pavucontrol — PulseAudio's GTK3 mixer, version 5.0 (the last gtkmm-3 line;
# 6.x requires GTK4). Upstream's only libcanberra use is the optional volume
# feedback beep, so a header-only stub and a fake pkg-config file replace the
# libcanberra/libltdl/libogg/libvorbis chain — Kelp ships no sound theme and
# stays minimal. The tarball has a pre-generated configure; intltool and
# gettext are host tools from CI.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "pavucontrol-$PAVUCONTROL_VERSION.tar.xz" \
    "https://freedesktop.org/software/pulseaudio/pavucontrol/pavucontrol-$PAVUCONTROL_VERSION.tar.xz"
SRC="$(extract_source "pavucontrol-$PAVUCONTROL_VERSION.tar.xz" "pavucontrol-$PAVUCONTROL_VERSION")"
cd "$SRC"

DEPS="$WORK/pavucontrol-deps"
stage_deps_prefix "$DEPS" gcc-runtime zlib libpng pcre2 libffi glib expat pixman \
    xorgproto xtrans libXau libXdmcp libxcb xcb-proto libX11 libXext libXrender \
    libXfixes libXcursor libXrandr libXinerama libXcomposite libXdamage libXi \
    libICE libSM freetype fontconfig harfbuzz fribidi cairo gdk-pixbuf \
    libxml2 dbus libXtst at-spi2-core libepoxy pango gtk3 \
    libdrm libXxf86vm mesa libsigcpp glibmm cairomm pangomm atkmm gtkmm \
    alsa-lib libsndfile json-glib pulseaudio
# libpulse needs libpulsecommon-17.0.so from PulseAudio's private libdir.
export LDFLAGS="$LDFLAGS -Wl,-rpath-link,$DEPS/usr/lib/pulseaudio"

# Header-only stand-in for libcanberra-gtk3 (volume feedback sound only).
install -d "$DEPS/usr/include" "$DEPS/usr/lib/pkgconfig"
cat > "$DEPS/usr/include/canberra-gtk.h" <<'EOF_HDR'
/* Kelp stub: pavucontrol only uses canberra for the optional volume feedback
 * beep. All entry points are no-ops so no sound daemon/theme is required. */
#ifndef KELP_CANBERRA_GTK_STUB_H
#define KELP_CANBERRA_GTK_STUB_H
#include <gtk/gtk.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct ca_context ca_context;
static inline ca_context *ca_gtk_context_get(void) { return NULL; }
static inline int ca_context_set_driver(ca_context *c, const char *driver)
{ (void)c; (void)driver; return 0; }
static inline int ca_context_playing(ca_context *c, uint32_t id, int *playing)
{ (void)c; (void)id; if (playing) *playing = 0; return 0; }
static inline int ca_context_change_device(ca_context *c, const char *device)
{ (void)c; (void)device; return 0; }
static inline int ca_gtk_play_for_widget(GtkWidget *w, uint32_t id, ...)
{ (void)w; (void)id; return 0; }
#define CA_PROP_EVENT_DESCRIPTION "event.description"
#define CA_PROP_EVENT_ID "event.id"
#define CA_PROP_CANBERRA_CACHE_CONTROL "canberra.cache-control"
#define CA_PROP_CANBERRA_ENABLE "canberra.enable"
#ifdef __cplusplus
}
#endif
#endif
EOF_HDR
cat > "$DEPS/usr/lib/pkgconfig/libcanberra-gtk3.pc" <<EOF_PC
prefix=/usr
Name: libcanberra-gtk3
Description: Kelp no-op stub (pavucontrol volume feedback beep)
Version: 0.30
Requires: gtk+-3.0
Cflags:
Libs:
EOF_PC

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --disable-static \
    --disable-nls

make -j"$JOBS"
make DESTDIR="$STAGE" install

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" "$STAGE/usr/share/gtk-doc" \
       "$STAGE/usr/share/locale"
find "$STAGE/usr/share/pavucontrol" -type f -name '*.glade' -exec chmod 0644 {} +

"$TOOLCHAIN/bin/$TARGET-strip" "$STAGE/usr/bin/pavucontrol"
for f in usr/bin/pavucontrol usr/share/applications/pavucontrol.desktop \
         usr/share/pavucontrol/pavucontrol.glade; do
    [ -e "$STAGE/$f" ] || { echo "pavucontrol: missing $f" >&2; exit 1; }
done
echo "pavucontrol: staged $PAVUCONTROL_VERSION"
