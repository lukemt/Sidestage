#!/bin/zsh
# Creates a stable self-signed code-signing identity in the login keychain.
# A stable identity keeps the app's designated requirement constant across
# rebuilds, so the Accessibility (TCC) grant survives. Run once per machine.
set -euo pipefail

IDENTITY="${SIDESTAGE_IDENTITY:-Sidestage Local Signing}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$IDENTITY" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "Identity '$IDENTITY' already exists in the login keychain."
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.conf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $IDENTITY
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$WORK/cert.conf" \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null

# The p12 password only protects the file for the seconds it exists in $WORK.
P12_PASS="sidestage-transient"
openssl pkcs12 -export -name "$IDENTITY" \
  -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -out "$WORK/identity.p12" -passout "pass:$P12_PASS"

security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$P12_PASS" \
  -T /usr/bin/codesign

echo "Created identity '$IDENTITY'."
echo "The first codesign run may ask to use the key: choose 'Always Allow'."
