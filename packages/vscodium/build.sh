#!/usr/bin/env bash
# vscodium — repackages the official prebuilt Linux x64 Electron tarball
# (upstream ships a self-contained app; Kelp does not rebuild Electron).
# Installed under /usr/share/codium with the upstream `bin/codium` launcher
# symlinked into /usr/bin. Only the en-US locale is kept; Chromium third-party
# notices are retained for license compliance. A desktop entry and the
# bundled app icon are installed for Kelp WM/desktop menus.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

TARBALL="VSCodium-linux-x64-$VSCODIUM_VERSION.tar.gz"
fetch_source "$TARBALL" \
    "https://github.com/VSCodium/vscodium/releases/download/$VSCODIUM_VERSION/$TARBALL"
# Upstream's tarball has no top-level directory, so extract it into a private
# source directory instead of using extract_source (which expects one).
SRC="$WORK/src/vscodium-$VSCODIUM_VERSION"
if [ ! -d "$SRC" ]; then
    mkdir -p "$SRC"
    log "Extracting $TARBALL"
    tar -xf "$SOURCES/$TARBALL" -C "$SRC"
fi

install -d "$STAGE/usr/share/codium" "$STAGE/usr/bin" \
    "$STAGE/usr/share/applications" \
    "$STAGE/usr/share/icons/hicolor/1024x1024/apps"
cp -a "$SRC/." "$STAGE/usr/share/codium/"

# The bundled Microsoft authentication extension ships MSAL binaries that
# link against WebKitGTK/Soup/Secret Service, which Kelp does not provide.
# Remove the extension so VSCodium stays within its declared dependency set.
rm -rf "$STAGE/usr/share/codium/resources/app/extensions/microsoft-authentication"

# Drop non-English locales (UI stays English; saves ~45 MB installed).
find "$STAGE/usr/share/codium/locales" -maxdepth 1 -type f \
    ! -name 'en-US.pak' -delete

chmod 0755 "$STAGE/usr/share/codium/codium" \
    "$STAGE/usr/share/codium/chrome_crashpad_handler" \
    "$STAGE/usr/share/codium/chrome-sandbox" \
    "$STAGE/usr/share/codium/bin/codium" \
    "$STAGE/usr/share/codium/bin/codium-tunnel"

ln -s /usr/share/codium/bin/codium "$STAGE/usr/bin/codium"
install -m 0644 "$SRC/resources/app/resources/linux/code.png" \
    "$STAGE/usr/share/icons/hicolor/1024x1024/apps/codium.png"
cat > "$STAGE/usr/share/applications/codium.desktop" <<'EOF_DESKTOP'
[Desktop Entry]
Name=VSCodium
Comment=Code editing. Redefined.
GenericName=Text Editor
Exec=/usr/share/codium/bin/codium %F
Icon=codium
Type=Application
StartupNotify=false
StartupWMClass=VSCodium
Categories=TextEditor;Development;IDE;
MimeType=text/plain;inode/directory;application/x-code-workspace;
Actions=new-empty-window;

[Desktop Action new-empty-window]
Name=New Empty Window
Exec=/usr/share/codium/bin/codium --new-window %F
Icon=codium
EOF_DESKTOP

[ -x "$STAGE/usr/share/codium/codium" ] \
    || { echo "vscodium: missing main binary" >&2; exit 1; }
[ -x "$STAGE/usr/share/codium/bin/codium" ] \
    || { echo "vscodium: missing bin/codium launcher" >&2; exit 1; }
[ -L "$STAGE/usr/bin/codium" ] \
    || { echo "vscodium: missing /usr/bin/codium" >&2; exit 1; }
[ -f "$STAGE/usr/share/codium/resources/app/product.json" ] \
    || { echo "vscodium: missing resources/app" >&2; exit 1; }
[ ! -e "$STAGE/usr/share/codium/resources/app/extensions/microsoft-authentication" ] \
    || { echo "vscodium: MSAL extension should be removed" >&2; exit 1; }
[ -f "$STAGE/usr/share/codium/locales/en-US.pak" ] \
    || { echo "vscodium: missing en-US locale" >&2; exit 1; }
[ -f "$STAGE/usr/share/icons/hicolor/1024x1024/apps/codium.png" ] \
    || { echo "vscodium: missing icon" >&2; exit 1; }
echo "vscodium: staged $VSCODIUM_VERSION"
