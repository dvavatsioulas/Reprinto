#!/bin/zsh
# Creates the stable "Reprinto Code Signing" identity in ~/.reprinto-signing, once.
# Every release must be signed with it: the in-app updater installs only builds signed with the
# same certificate, and macOS keeps the Documents permission only while the signature stays the same.
# Back the folder up. If it is lost, installed copies can no longer update themselves.
set -euo pipefail
SIGNING=~/.reprinto-signing
KEYCHAIN=$SIGNING/signing.keychain-db
[[ -e $SIGNING ]] && { echo "$SIGNING already exists. Not touching it." >&2; exit 1; }
mkdir -m 700 $SIGNING
WORK=$(mktemp -d)
trap 'rm -rf $WORK' EXIT
PASSWORD=$(openssl rand -hex 24)
print -rn -- $PASSWORD > $SIGNING/keychain-password
chmod 600 $SIGNING/keychain-password

openssl req -x509 -newkey rsa:3072 -nodes -days 36500 -subj "/CN=Reprinto Code Signing" \
  -addext "basicConstraints=critical,CA:false" -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" -keyout $WORK/key.pem -out $WORK/cert.pem 2>/dev/null
# macOS imports only the older PKCS#12 encryption.
openssl pkcs12 -export -inkey $WORK/key.pem -in $WORK/cert.pem -out $WORK/identity.p12 -passout pass:$PASSWORD \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1

security create-keychain -p $PASSWORD $KEYCHAIN
security set-keychain-settings $KEYCHAIN # no auto-lock; build.sh locks it after use
security import $WORK/identity.p12 -k $KEYCHAIN -P $PASSWORD -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k $PASSWORD $KEYCHAIN >/dev/null
security lock-keychain $KEYCHAIN
HASH=$(openssl x509 -in $WORK/cert.pem -outform der | shasum -a 1 | cut -d' ' -f1)
echo "Created $SIGNING (certificate SHA-1 $HASH)."
echo "Back up this folder somewhere safe. Without it, installed copies cannot update."
