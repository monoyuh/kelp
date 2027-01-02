#!/usr/bin/env bash
# Compatibility launcher for the Rust kernel config generator (gen-config/).
# Usage: gen-config.sh <kernel-source-dir> <output-config>
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
exec cargo run --quiet --release --locked --manifest-path "$root/Cargo.toml" \
    -p kelp-genconfig -- "$@"
