#!/usr/bin/env bash
# libostree — content-addressed OS tree library used by Flatpak. Built with
# curl, GPGME, OpenSSL checksums/signatures and libarchive support, and
# without libsoup, composefs, SELinux, Avahi, libmount, systemd or rofiles-fuse.
#
# Upstream uses <ext2fs/ext2_fs.h> and the e2p pkg-config package only for
# the ext2 immutable ioctl constants. Replace those with the equivalent
# <linux/fs.h> definitions so e2fsprogs is not needed, and drop the e2p
# check from the generated configure script (the tarball does not need
# autoconf to rebuild it).
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "libostree-$LIBOSTREE_VERSION.tar.xz" \
    "https://github.com/ostreedev/ostree/releases/download/v$LIBOSTREE_VERSION/libostree-$LIBOSTREE_VERSION.tar.xz"
SRC="$(extract_source "libostree-$LIBOSTREE_VERSION.tar.xz" "libostree-$LIBOSTREE_VERSION")"
cd "$SRC"

command -v bison >/dev/null 2>&1 || die "libostree: missing build tool bison"
DEPS="$WORK/libostree-deps"
stage_deps_prefix "$DEPS" \
    zlib pcre2 libffi glib xz zstd libarchive curl openssl \
    libgpg-error libassuan gpgme

# Replace e2fsprogs headers/constants with Linux fs.h.
sed -i 's|#include <ext2fs/ext2_fs.h>|#include <linux/fs.h>|' \
    src/libostree/ostree-linuxfsutil.c \
    src/libostree/ostree-repo-commit.c
sed -i \
    -e 's/EXT2_IOC_GETFLAGS/FS_IOC_GETFLAGS/g' \
    -e 's/EXT2_IOC_SETFLAGS/FS_IOC_SETFLAGS/g' \
    -e 's/EXT2_IMMUTABLE_FL/FS_IMMUTABLE_FL/g' \
    src/libostree/ostree-linuxfsutil.c
if grep -REq 'ext2fs/ext2_fs.h|EXT2_' src/libostree; then
    die "libostree: e2p references remain after patching"
fi

sed -i '/^PKG_CHECK_MODULES(OT_DEP_E2P, e2p)$/d' configure.ac
e2p_check=$(grep -n 'checking for e2p' configure | head -1 | cut -d: -f1)
curl_line=$(grep -n '^CURL_DEPENDENCY=7\.29\.0$' configure | head -1 | cut -d: -f1)
[ -n "$e2p_check" ] && [ -n "$curl_line" ] \
    || die "libostree: could not locate e2p block in configure"
[ "$(sed -n "$((e2p_check - 1))p" configure)" = "pkg_failed=no" ] \
    || die "libostree: unexpected e2p configure block"
sed -i "$((e2p_check - 1)),$((curl_line - 1))d" configure
touch configure

# AC_PROG_YACC insists on the exact string "bison -y"; maintainer mode is
# disabled so touching configure.ac/configure never triggers autoreconf.
export YACC="bison -y"
if [ -x "$DEPS/usr/bin/glib-mkenums" ]; then
    export GLIB_MKENUMS="$DEPS/usr/bin/glib-mkenums"
fi

./configure \
    --host="$TARGET" \
    --build=x86_64-pc-linux-gnu \
    --prefix=/usr \
    --libdir=/usr/lib \
    --sysconfdir=/etc \
    --disable-static \
    --disable-maintainer-mode \
    --with-curl \
    --with-gpgme \
    --with-openssl \
    --with-libarchive \
    --without-soup3 \
    --without-soup \
    --without-composefs \
    --without-selinux \
    --without-avahi \
    --without-libmount \
    --without-libsystemd \
    --disable-rofiles-fuse \
    --disable-introspection \
    --disable-man \
    --disable-gtk-doc

# Building only the library bypasses Automake's `all` prerequisite on
# BUILT_SOURCES, so materialize the libglnx config header and generated
# enum headers first instead of relying on the implicit dependency files.
make ./libglnx-config.h src/libostree/ostree-enumtypes.h \
    src/libostree/ostree-enumtypes.c
make -j"$JOBS" libostree-1.la
make DESTDIR="$STAGE" \
    install-libLTLIBRARIES install-libostreeincludeHEADERS install-pkgconfigDATA

rm -rf "$STAGE/usr/share/doc" "$STAGE/usr/share/man" \
    "$STAGE/usr/share/gtk-doc" "$STAGE/usr/share/info"
rm -f "$STAGE"/usr/lib/*.la
find "$STAGE/usr/lib" -maxdepth 1 -type f -name 'libostree-1.so.*' \
    -exec "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded {} +
for f in usr/lib/libostree-1.so.1 usr/include/ostree-1/ostree.h \
         usr/include/ostree-1/ostree-version.h \
         usr/lib/pkgconfig/ostree-1.pc; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "libostree: missing $f" >&2; exit 1; }
done
echo "libostree: staged $LIBOSTREE_VERSION"
