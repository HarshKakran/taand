#!/bin/sh
# Makes the free certificate that lets macOS recognise Taand after an update.
# It goes in your login keychain. Delete "Taand Local Signing" in Keychain
# Access to undo it. Does nothing if it is already there.
set -eu
NAME="Taand Local Signing"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then exit 0; fi

DIR=$(mktemp -d)   # only this account can read it
trap 'rm -rf "$DIR"' EXIT
cat > "$DIR/about" <<CNF
[req]
distinguished_name = name
x509_extensions = use
prompt = no
[name]
CN = $NAME
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
PASS=$(/usr/bin/openssl rand -hex 16)
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$DIR/about" -keyout "$DIR/key" -out "$DIR/cert" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$DIR/key" -in "$DIR/cert" -name "$NAME" -out "$DIR/both" -passout "pass:$PASS"
# Only Apple's codesign may use the key without asking you.
security import "$DIR/both" -f pkcs12 -P "$PASS" -T /usr/bin/codesign >/dev/null
