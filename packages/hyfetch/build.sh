#!/usr/bin/env bash
# hyfetch — Rust rewrite of neofetch with pride flags. The build script embeds
# the distro/font/preset data and the neofetch fallback script into the
# binary, so only the executable needs installing. Cargo fetches crates from
# crates.io at build time (CI has network); --locked honours Cargo.lock.
# fastfetch is a runtime dependency so the default backend works without bash
# (Kelp is BusyBox/ash only).
set -euo pipefail
source "$ROOT/scripts/lib.sh"

fetch_source "hyfetch-$HYFETCH_VERSION.tar.gz" \
    "https://github.com/hykilpikonna/hyfetch/archive/refs/tags/$HYFETCH_VERSION.tar.gz"
SRC="$(extract_source "hyfetch-$HYFETCH_VERSION.tar.gz" "hyfetch-$HYFETCH_VERSION")"

for tool in cargo rustc; do
    command -v "$tool" >/dev/null 2>&1 || die "hyfetch: missing build tool $tool"
done

TARGET_DIR="$WORK/cargo-hyfetch"
rm -rf "$TARGET_DIR"
CARGO_TARGET_DIR="$TARGET_DIR" \
RUSTFLAGS="${RUSTFLAGS:-} -C target-cpu=$X86_64_LEVEL" \
    cargo build --release --locked \
    --manifest-path "$SRC/Cargo.toml" \
    -p hyfetch --bin hyfetch

install -D -m 0755 "$TARGET_DIR/release/hyfetch" "$STAGE/usr/bin/hyfetch"
"$TOOLCHAIN/bin/$TARGET-strip" --strip-unneeded "$STAGE/usr/bin/hyfetch"
[ -x "$STAGE/usr/bin/hyfetch" ] || { echo "hyfetch: missing binary" >&2; exit 1; }
echo "hyfetch: staged $HYFETCH_VERSION"
