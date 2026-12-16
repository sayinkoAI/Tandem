#!/bin/sh
# Make the certificate that signs every release of Tandem. Run once, ever.
#
# macOS remembers privacy permissions by who signed an app. Signing every release with this
# one certificate is what lets people update Tandem without granting Accessibility and
# Screen Recording again. Lose the private key and the next release asks everyone to grant
# them once more. Anyone who gets the key can sign an update that inherits those permissions.
# So: back it up (Keychain Access, "Tandem Release Signing", export as .p12) and keep it private.
set -eu
name="Tandem Release Signing"
if security find-certificate -c "$name" >/dev/null 2>&1; then
    echo "\"$name\" is already in your keychain. Nothing was changed."
    exit 0
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/cert.conf" <<CONF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF
# Apple's own openssl, so the bundle below is in a form the keychain accepts.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$work/cert.conf" \
    -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
# The password only protects the bundle for the moment it sits in a private temporary folder.
pass="$(/usr/bin/openssl rand -hex 16)"
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" -name "$name" \
    -out "$work/release.p12" -passout "pass:$pass"
security import "$work/release.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$pass" -T /usr/bin/codesign
echo "Created \"$name\" in your login keychain. Back it up now: Keychain Access, find it, File > Export Items."
