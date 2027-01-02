#!/usr/bin/env bash
# glibc — the C library from the Kelp toolchain sysroot.
#
# On x86-64 glibc installs its runtime shared objects and dynamic loader into
# the "shared library directory" (here /lib64) and its development files
# (crt*.o, *.a, linker scripts, headers) into /usr/lib and /usr/include.
# /lib64 and /usr/lib are both in the loader's built-in search path
# (default-rpath = slibdir:libdir). GCC runtime libraries are owned by the
# gcc-runtime package instead, so they are excluded here.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

if [ -f "$SYSROOT/lib64/libc.so.6" ]; then
    rtdir="$SYSROOT/lib64"
    rtdest="$STAGE/lib64"
elif [ -f "$SYSROOT/usr/lib/libc.so.6" ]; then
    rtdir="$SYSROOT/usr/lib"
    rtdest="$STAGE/usr/lib"
else
    echo "glibc: no libc.so.6 under $SYSROOT/lib64 or $SYSROOT/usr/lib" >&2
    find "$SYSROOT" -maxdepth 3 \( -name 'libc.so.6' -o -name 'ld-linux*' \) >&2 || true
    exit 1
fi

mkdir -p "$rtdest" "$STAGE/usr/lib"
cp -a "$rtdir/." "$rtdest/"
cp -a "$SYSROOT/usr/lib/." "$STAGE/usr/lib/"
cp -a "$SYSROOT/usr/include" "$STAGE/usr/include"

# GCC runtime libraries live in /usr/lib via gcc-runtime, never in glibc.
rm -f "$rtdest"/libgcc_s.so* "$rtdest"/libstdc++.so* "$rtdest"/libgomp.so* \
      "$rtdest"/libatomic.so* "$rtdest"/libquadmath.so* "$rtdest"/libitm.so* \
      "$rtdest"/libssp.so* 2>/dev/null || true
rm -f "$STAGE/usr/lib"/libgcc_s.so* "$STAGE/usr/lib"/libstdc++.so* \
      "$STAGE/usr/lib"/libgomp.so* "$STAGE/usr/lib"/libatomic.so* \
      "$STAGE/usr/lib"/libquadmath.so* 2>/dev/null || true

# The canonical interpreter path is /lib64/ld-linux-x86-64.so.2. If glibc put
# the real loader in /usr/lib, expose it there through a relative symlink.
if [ "$rtdir" = "$SYSROOT/usr/lib" ] && [ -f "$STAGE/usr/lib/ld-linux-x86-64.so.2" ]; then
    mkdir -p "$STAGE/lib64"
    ln -sfn ../usr/lib/ld-linux-x86-64.so.2 "$STAGE/lib64/ld-linux-x86-64.so.2"
fi
[ -e "$STAGE/lib64/ld-linux-x86-64.so.2" ] || [ -L "$STAGE/lib64/ld-linux-x86-64.so.2" ] || {
    echo "glibc: dynamic loader missing from staged package" >&2
    exit 1
}

# Strip debug/symbol tables from the runtime shared objects. Static archives,
# startup objects and linker scripts in /usr/lib stay untouched for the later
# build-time stages (and are filtered out of the .prg at pack time anyway).
for dir in "$rtdest" "$STAGE/usr/lib"; do
    for f in "$dir"/*.so* "$dir"/ld-linux*; do
        [ -f "$f" ] && [ ! -L "$f" ] || continue
        [ "$(dd if="$f" bs=4 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 7f454c46 ] || continue
        "$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$f"
    done
done

# Prune glibc's character-set conversion tables. Keep the base config set
# (ISO-8859-1/15, CP1252, ANSI_X3.110, UTF-7/16/32, UNICODE) plus common
# single-byte Western, Central-European and Cyrillic charsets. UTF-8 needs
# no module; the huge CJK and legacy EBCDIC tables are dropped.
GCONV="$STAGE/usr/lib/gconv"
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
            if [ "$name" = "$allowed" ]; then
                keep=1
                break
            fi
        done
        [ "$keep" = 1 ] || rm -f "$f"
    done
    # Keep iconv -l consistent with what is actually installed.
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

rm -f "$STAGE/usr/lib/gconv/gconv-modules.cache" 2>/dev/null || true
echo "glibc: staged $(du -sh "$STAGE" | cut -f1) (runtime in /${rtdest#"$STAGE/"})"
