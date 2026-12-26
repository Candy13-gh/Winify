#!/bin/bash
# One-time, explicit opt-in. Never run this from a normal build.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
name="Winify Local Development"
keychain="$HOME/Library/Keychains/login.keychain-db"
config=.winify-signing-identity
if [[ -e "$config" || -L "$config" ]]; then
    echo "Signing is already configured in $config. Keeping it unchanged." >&2
    exit 1
fi
if [[ ! -f "$keychain" ]]; then
    echo "Login keychain not found." >&2
    exit 1
fi

# Reuse the same identity on subsequent checkouts. Do not replace a missing
# private key, or silently choose between multiple matching certificates.
certificates() {
    /usr/bin/security find-certificate -a -Z -c "$name" "$keychain" |
        /usr/bin/awk '/^SHA-1 hash: / { print $3 }'
}
fingerprint=$(certificates)
if [[ -z "$fingerprint" ]]; then
    work=$(mktemp -d "${TMPDIR:-/tmp}/winify-sign.XXXXXXXX")
    trap 'rm -f "$work/key.pem" "$work/cert.pem" "$work/identity.pem"; rmdir "$work"' EXIT
    # A single self-signed leaf for code signing only. No CA or trust changes.
    /usr/bin/openssl req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
        -subj "/CN=$name" -addext 'basicConstraints=critical,CA:FALSE' \
        -addext 'keyUsage=critical,digitalSignature' -addext 'extendedKeyUsage=critical,codeSigning' \
        -keyout "$work/key.pem" -out "$work/cert.pem"
    cat "$work/cert.pem" "$work/key.pem" > "$work/identity.pem"
    /usr/bin/security import "$work/identity.pem" -k "$keychain" -f pemseq -x -T /usr/bin/codesign
    fingerprint=$(certificates)
fi
if [[ ! "$fingerprint" =~ ^[[:xdigit:]]{40}$ ]] ||
   ! /usr/bin/security find-identity -p codesigning "$keychain" | grep -Fq "$fingerprint \"$name\""; then
    echo "Expected one $name certificate with a matching signing key. Check Keychain Access." >&2
    exit 1
fi
(set -C; printf '%s\n' "$fingerprint" > "$config")
echo "Configured $name for this checkout."
