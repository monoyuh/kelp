#!/usr/bin/env bash
# lib32-glibc — 32-bit i686 glibc from the second toolchain sysroot.
#
# On i686 glibc installs its runtime shared objects and dynamic loader into
# /lib (slibdir /lib, rtlddir /lib) and its development files into /usr/lib32.
# The built-in loader search path is /lib:/usr/lib32, so 32-bit binaries built
# against this package find /lib/ld-linux.so.2 without touching the 64-bit
# /lib64 or /usr/lib directories.
set -euo pipefail
source "$ROOT/scripts/lib32.sh"
require_toolchain32

[ -f "$SYSROOT32/lib/libc.so.6" ] \
    || { echo "lib32-glibc: missing $SYSROOT32/lib/libc.so.6" >&2; exit 1; }
[ -e "$SYSROOT32/lib/ld-linux.so.2" ] \
    || { echo "lib32-glibc: missing $SYSROOT32/lib/ld-linux.so.2" >&2; exit 1; }

mkdir -p "$STAGE/lib" "$STAGE/usr/lib32"
cp -a "$SYSROOT32/lib/." "$STAGE/lib/"
cp -a "$SYSROOT32/usr/lib32/." "$STAGE/usr/lib32/"
cp -a "$SYSROOT32/usr/include" "$STAGE/usr/include"

# GCC runtime libraries are owned by lib32-gcc-runtime, never by glibc.
for dir in "$STAGE/lib" "$STAGE/usr/lib32"; do
    rm -f "$dir"/libgcc_s.so* "$dir"/libstdc++.so* "$dir"/libgomp.so* \
          "$dir"/libatomic.so* "$dir"/libquadmath.so* "$dir"/libitm.so* \
          "$dir"/libssp.so* 2>/dev/null || true
done

strip32="$TOOLCHAIN32/bin/$TARGET32-strip"
[ -x "$strip32" ] || { echo "lib32-glibc: missing $strip32" >&2; exit 1; }
for dir in "$STAGE/lib" "$STAGE/usr/lib32"; do
    for f in "$dir"/*.so* "$dir"/ld-linux*; do
        [ -f "$f" ] && [ ! -L "$f" ] || continue
        [ "$(dd if="$f" bs=4 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ] || continue
        "$strip32" --strip-unneeded "$f"
    done
done

# Keep the same compact set of charset conversion modules as the 64-bit glibc
# package (base config set + common Western/Central-European/Cyrillic tables).
GCONV="$STAGE/usr/lib32/gconv"
GCONV_KEEP="
ANSI_X3.110.so CP1125.so CP1250.so CP1251.so CP1252.so CP1253.so CP1254.so
CP1255.so CP1256.so CP1257.so CP1258.so IBM850.so IBM852.so IBM855.so
IBM857.so IBM858.so IBM860.so IBM861.so IBM862.so IBM863.so IBM865.so
IBM866.so ISO8859-1.so ISO8859-2.so ISO8859-3.so ISO8859-4.so ISO8859-5.so
ISO8859-6.so ISO8859-7.so ISO8859-8.so ISO8859-9.so ISO8859-9E.so
ISO8859-10.so ISO8859-11.so ISO8859-13.so ISO8859-14.so ISO8859-15.so
ISO8859-16.so KOI8-R.so KOI8-RU.so KOI8-T.so KOI8-U.so MACINTOSH.so
MAC-CENTRALEUROPE.so UNICODE.so UTF-7.so UTF-16.so UTF-32.so
"
if [ -d "$GCONV" ]; then
    for f in "$GCONV"/*.so; do
        [ -e "$f" ] || continue
        name=${f##*/}
        keep=0
        for allowed in $GCONV_KEEP; do
            if [ "$name" = "$allowed" ]; then keep=1; break; fi
        done
        [ "$keep" = 1 ] || rm -f "$f"
    done
    if [ -f "$GCONV/gconv-modules.d/gconv-modules-extra.conf" ]; then
        python3 - "$GCONV" $GCONV_KEEP <<'PY'
import os
import sys

gconv, keep = sys.argv[1], set(sys.argv[2:])
extra = os.path.join(gconv, "gconv-modules.d", "gconv-modules-extra.conf")
lines = open(extra, errors="replace").read().splitlines()


def module_file(line):
    p = line.split()
    if len(p) < 4 or p[0] != "module":
        return None
    name = p[3].split("/")[-1]
    return name if name.endswith(".so") else name + ".so"


kept_charsets = set()
for line in lines:
    if module_file(line) in keep:
        p = line.split()
        for cs in (p[1], p[2]):
            if cs != "INTERNAL":
                kept_charsets.add(cs.rstrip("/"))

out = []
for line in lines:
    s = line.strip()
    if not s or s.startswith("#"):
        out.append(line)
        continue
    p = s.split()
    if p[0] == "module" and len(p) >= 4:
        if module_file(line) in keep:
            out.append(line)
    elif p[0] == "alias" and len(p) >= 3:
        if p[2].rstrip("/") in kept_charsets:
            out.append(line)
with open(extra, "w") as f:
    f.write("\n".join(out) + "\n")
PY
    fi
fi
rm -f "$STAGE/usr/lib32/gconv/gconv-modules.cache" 2>/dev/null || true

for f in lib/ld-linux.so.2 lib/libc.so.6 usr/lib32/libc.so usr/lib32/crt1.o; do
    [ -e "$STAGE/$f" ] || [ -L "$STAGE/$f" ] \
        || { echo "lib32-glibc: missing $f" >&2; exit 1; }
done
echo "lib32-glibc: staged $(du -sh "$STAGE" | cut -f1) (runtime in /lib, libs in /usr/lib32)"
