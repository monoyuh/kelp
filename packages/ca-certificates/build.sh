#!/usr/bin/env bash
# ca-certificates — the Mozilla root CA bundle as published by curl.se.
# Installed as one PEM file; /etc/ssl/cert.pem is the conventional symlink.
set -euo pipefail
source "$ROOT/scripts/lib.sh"

bundle="cacert-$CA_CERTIFICATES_VERSION.pem"
fetch_source "$bundle" "https://curl.se/ca/$bundle"

install -D -m 0644 "$SOURCES/$bundle" "$STAGE/etc/ssl/certs/ca-certificates.crt"
ln -sfn certs/ca-certificates.crt "$STAGE/etc/ssl/cert.pem"

# Guard against a truncated or HTML error page slipping into the package.
grep -q 'BEGIN CERTIFICATE' "$STAGE/etc/ssl/certs/ca-certificates.crt" \
    || { echo "ca-certificates: bundle contains no certificates" >&2; exit 1; }
echo "ca-certificates: staged $CA_CERTIFICATES_VERSION ($(grep -c 'BEGIN CERTIFICATE' "$STAGE/etc/ssl/certs/ca-certificates.crt") roots)"
