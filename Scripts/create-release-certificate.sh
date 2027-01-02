#!/bin/zsh
# Creates the certificate that signs the published versions, once. With the same one in all of them, macOS takes them for the same
# app and keeps the Apple Music permission from one to the next. It is free, and it does not replace Apple's notarization.
#
# Usage: Scripts/create-release-certificate.sh [<file>]       by default ~/.config/presto/release-signing.p12
#
# It asks for a new password, leaves the certificate and its private key in that file, to keep a copy of it, puts them in the login
# keychain, where codesign finds them, and writes the public fingerprint in Scripts/release-certificate. What to do next: docs/UPDATES.md.
#
# Not with Keychain Access: that one puts an email address in the certificate, which goes inside every copy, and it lasts a year.
set -euo pipefail
cd "$(dirname "$0")/.."
FILE=${1:-$HOME/.config/presto/release-signing.p12} PIN=Scripts/release-certificate
fail() { print -u2 "✗ $1"; exit 1 }
# Never over another one: with a new one, everybody is asked for the permission again.
[[ ! -e "$FILE" ]] || fail "There is already something at $FILE"
[[ ! -e "$PIN" ]] || fail "There is already a certificate for the published versions: $(<$PIN)"

password="" again=""
[[ ! -t 0 ]] || print -n "New password for the file: "
read -rs password || true; [[ ! -t 0 ]] || print -n "\nOnce more: "
read -rs again || true; [[ ! -t 0 ]] || print
[[ -n "$password" && "$password" == "$again" ]] || fail "The two passwords are not the same, or they are empty. Nothing has been created."

mkdir -p "${FILE:h}"
umask 077
WORK=$(mktemp -d "${TMPDIR:-/tmp}/presto-certificate.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/config" <<'END'
[req]
distinguished_name = name
x509_extensions = use
prompt = no
[name]
CN = Presto Releases
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
END
# The one in macOS: the keychain does not open the files that newer versions of openssl write.
/usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 9125 -config "$WORK/config" -keyout "$WORK/key" -out "$WORK/certificate" 2> /dev/null
PASSWORD=$password /usr/bin/openssl pkcs12 -export -inkey "$WORK/key" -in "$WORK/certificate" -name "Presto Releases" -out "$WORK/p12" -passout env:PASSWORD
security import "$WORK/p12" -k "${PRESTO_RELEASE_KEYCHAIN:-$(security login-keychain | tr -d ' "')}" -f pkcs12 -P "$password" -T /usr/bin/codesign > /dev/null
mv -n "$WORK/p12" "$FILE"
fingerprint=$(/usr/bin/openssl x509 -in "$WORK/certificate" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')
umask 022
print -r -- "$fingerprint" > "$PIN"
print "Certificate and private key: $FILE"
print "Public fingerprint, in $PIN: $fingerprint"
print "Now save a copy of the file and its password, and commit $PIN. See docs/UPDATES.md."
