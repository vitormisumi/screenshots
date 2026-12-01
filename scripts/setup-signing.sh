#!/bin/bash
#
# setup-signing.sh — optional stable self-signed identity for local builds.
#
# Ad-hoc signing changes the code signature on every rebuild, so macOS forgets
# the Screen Recording permission and asks again. Creating one stable local
# identity fixes that.
#
# Usage:
#   scripts/setup-signing.sh            # report whether the identity exists
#   scripts/setup-signing.sh --create   # create it (prompts for keychain access)
#
# The Makefile signs the installed app with "Screenshots Local" when present and
# falls back to ad-hoc signing otherwise.

set -euo pipefail

IDENTITY="Screenshots Local"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning 2>/dev/null | grep -q "${IDENTITY}"; then
    echo "Stable identity present: ${IDENTITY}"
    security find-identity -v -p codesigning 2>/dev/null | grep "${IDENTITY}"
    exit 0
fi

if [[ "${1:-}" != "--create" ]]; then
    cat <<EOF
No stable signing identity named "${IDENTITY}" found.
The Makefile will fall back to ad-hoc signing, which may reset Screen Recording
permission after each rebuild.

Create the identity with:
    scripts/setup-signing.sh --create
EOF
    exit 0
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

echo "Generating self-signed code signing certificate..."
openssl req -x509 -newkey rsa:2048 \
    -keyout "${WORK_DIR}/key.pem" \
    -out "${WORK_DIR}/cert.pem" \
    -days 3650 -nodes \
    -subj "/CN=${IDENTITY}" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" >/dev/null 2>&1

openssl pkcs12 -export \
    -out "${WORK_DIR}/identity.p12" \
    -inkey "${WORK_DIR}/key.pem" \
    -in "${WORK_DIR}/cert.pem" \
    -passout pass:screenshots >/dev/null 2>&1

echo "Importing into the login keychain (may prompt for access)..."
security import "${WORK_DIR}/identity.p12" \
    -k "${KEYCHAIN}" \
    -P screenshots \
    -T /usr/bin/codesign >/dev/null

security add-trusted-cert -d -r trustRoot -k "${KEYCHAIN}" "${WORK_DIR}/cert.pem"

echo "Created identity: ${IDENTITY}"
echo "Run 'make install' to sign the installed app with it."
