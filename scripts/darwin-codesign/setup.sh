#!/usr/bin/env bash
# Usage (as root): setup.sh IDENTITY KEYCHAIN
# Creates a self-signed code signing identity, once.
set -euo pipefail

identity=$1
keychain=$2
security=${SECURITY:-/usr/bin/security}
openssl=${OPENSSL:-/usr/bin/openssl}

# A second identity would change the signature and drop every grant.
found=$("$security" find-identity -p codesigning "$keychain" || true)
if [[ $found == *"\"$identity\""* ]]; then
  echo "darwin-codesign: identity '$identity' already exists" >&2
  exit 0
fi

umask 077
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cat >"$tmp/cert.conf" <<CONF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $identity
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF

"$openssl" req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$tmp/cert.conf" -keyout "$tmp/key.pem" -out "$tmp/cert.pem"

# Throwaway: only protects the bundle between export and import.
pass=$$$RANDOM$RANDOM
"$openssl" pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
  -name "$identity" -out "$tmp/id.p12" -passout "pass:$pass"
"$security" import "$tmp/id.p12" -k "$keychain" -P "$pass" -T /usr/bin/codesign
