#!/bin/zsh
# One-time setup: creates a self-signed "DiskCleanerX Local Signing" code-signing certificate in your
# login keychain. build.sh then signs every build with the same identity, so macOS remembers the
# permissions you grant (Downloads, Full Disk Access) instead of asking again after each rebuild.
#
# macOS will ask for your login password once, to trust the certificate for code signing.
# To remove it later: Keychain Access → login → My Certificates → delete "DiskCleanerX Local Signing".
set -euo pipefail

NAME="DiskCleanerX Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "$NAME"; then
    echo "✔ \"$NAME\" already exists – nothing to do."
    exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

echo "▸ Creating certificate"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -out "$TMP/identity.p12" -passout pass:maccleaner -name "$NAME"

echo "▸ Importing into your login keychain (only codesign may use the key)"
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P maccleaner -T /usr/bin/codesign >/dev/null

echo "▸ Trusting it for code signing – macOS asks for your password now"
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

echo "✔ Done. Run ./build.sh – builds are now signed with \"$NAME\"."
