#!/bin/zsh
# Prepara el zip de una versión: build/release/Presto-<versión>.zip, con su SHA-256.
#
# Uso: Scripts/release.sh <versión>       por ejemplo: Scripts/release.sh 0.1.0
#
# Solo lo deja en el disco: ni sube nada ni toca GitHub. La versión tiene que ser la de
# MARKETING_VERSION en project.yml. The app is not notarized. It is signed with the certificate of the published versions, the one in
# Scripts/release-certificate and never the local one: it has to be the same in every version, so that macOS keeps the Apple Music
# permission. PRESTO_RELEASE_KEYCHAIN says which keychain it is in, if it is not the usual one.
#
# It also leaves Presto-<version>.update.json, which is what installed copies read to update themselves, signed with the
# private key in PRESTO_UPDATE_KEY_FILE (by default ~/.config/presto/update-signing.key). See docs/UPDATES.md.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=${1:-}
[[ -n "$VERSION" ]] || { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
EXPECTED=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)".*/\1/p' project.yml)
# Installed copies look for the files of a version by its three numbers: 0.3 would be published and nobody would be offered it.
[[ "$VERSION" =~ '^(0|[1-9][0-9]*)[.](0|[1-9][0-9]*)[.](0|[1-9][0-9]*)$' ]] || { echo "✗ The version has to be three numbers, such as 0.2.0, and it is $VERSION" >&2; exit 1; }
[[ "$VERSION" == "$EXPECTED" ]] || { echo "Has pedido la $VERSION, pero project.yml dice $EXPECTED (MARKETING_VERSION)" >&2; exit 1; }
[[ -z "$(git status --porcelain 2>/dev/null)" ]] || echo "Aviso: hay cambios sin guardar en git; el zip no corresponderá a ningún commit." >&2

# Before compiling, which takes minutes. A version without its key could never be updated, and one signed with another would
# be rejected by every installed copy.
KEY_FILE=${PRESTO_UPDATE_KEY_FILE:-$HOME/.config/presto/update-signing.key}
PUBLIC_KEY=$(sed -n 's/^ *PrestoUpdateKey: *"\(.*\)".*/\1/p' project.yml)
[[ -n "$PUBLIC_KEY" ]] || { echo "✗ NO UPDATE KEY: PrestoUpdateKey is empty in project.yml. Create the key first, following docs/UPDATES.md." >&2; exit 1; }
[[ -f "$KEY_FILE" ]] || { echo "✗ The private key is not at $KEY_FILE. Put it back, or say where it is in PRESTO_UPDATE_KEY_FILE. See docs/UPDATES.md." >&2; exit 1; }
swift build --package-path Packages/PrestoKit --product UpdateSigner >&2
SIGNER="$(swift build --package-path Packages/PrestoKit --show-bin-path)/UpdateSigner"
# To change the key, one version carries the new one and is signed with the previous one, the one installed copies know.
[[ "$("$SIGNER" public-key "$KEY_FILE")" == "${PRESTO_UPDATE_PREVIOUS_KEY:-$PUBLIC_KEY}" ]] || { echo "✗ The key in $KEY_FILE is not the pair of the one in project.yml: nobody could install this version." >&2; exit 1; }
if [[ -n "${PRESTO_UPDATE_PREVIOUS_KEY:-}" ]]; then
  # Whoever installs it will only trust the new key. Without its private half, it would be the last version they get.
  [[ -f "${PRESTO_UPDATE_NEW_KEY_FILE:-}" ]] || { echo "✗ To change the key, say in PRESTO_UPDATE_NEW_KEY_FILE where the new private key is. See docs/UPDATES.md." >&2; exit 1; }
  [[ "$("$SIGNER" public-key "$PRESTO_UPDATE_NEW_KEY_FILE")" == "$PUBLIC_KEY" ]] || { echo "✗ The new key in $PRESTO_UPDATE_NEW_KEY_FILE is not the pair of the one in project.yml: whoever installed this version could never update again." >&2; exit 1; }
fi

CERTIFICATE=$(cat Scripts/release-certificate 2>/dev/null || true)
[[ "$CERTIFICATE" =~ '^[0-9A-F]{40}$' ]] || { echo "✗ NO CERTIFICATE: Scripts/release-certificate is missing or is not a fingerprint. Create it with Scripts/create-release-certificate.sh, following docs/UPDATES.md." >&2; exit 1; }
KEYCHAIN=(${PRESTO_RELEASE_KEYCHAIN:+"$PRESTO_RELEASE_KEYCHAIN"})
[[ "$(security find-identity -p codesigning $KEYCHAIN)" == *"$CERTIFICATE"* ]] || { echo "✗ The certificate $CERTIFICATE is not in the keychain of this Mac. Open your copy of release-signing.p12 to put it back. See docs/UPDATES.md." >&2; exit 1; }

BUILT=$(Scripts/build.sh Release --publica | tail -1)
[[ -d "$BUILT" ]] || { echo "La compilación no ha dejado ninguna app" >&2; exit 1; }

# Cada vez en una carpeta nueva: nunca se mezcla con restos de otra versión y no hay que borrar nada.
OUT=build/release
mkdir -p "$OUT"
STAGE=$(mktemp -d "$OUT/paso-$VERSION.XXXXXX")
APP="$STAGE/Presto.app" ZIP="$OUT/Presto-$VERSION.zip"
ditto "$BUILT" "$APP"
# Atributos del Mac que compila: en el zip serían archivos «._» que rompen la firma al descomprimir.
xattr -cr "$APP"
# GRDB y Nuke van dentro del ejecutable: su licencia, MIT, pide que su aviso acompañe a cada copia. En
# THIRD-PARTY-NOTICES.md están además los del código que GRDB toma de otros.
LICENSES="$APP/Contents/Resources/Licenses"
mkdir -p "$LICENSES"
cp LICENSE "$LICENSES/Presto.txt"
cp THIRD-PARTY-NOTICES.md "$LICENSES/Third-Party-Notices.md"
cp build/SourcePackages/checkouts/GRDB.swift/LICENSE "$LICENSES/GRDB.txt"
cp build/SourcePackages/checkouts/Nuke/LICENSE "$LICENSES/Nuke.txt"
# La tabla de depuración guarda la ruta de cada archivo compilado, con el nombre de usuario dentro. Los
# nombres de las funciones se quedan: sirven para leer un informe de fallo.
strip -S "$APP/Contents/MacOS/Presto" 2> /dev/null
# Se firma otra vez entera, con el permiso de la ubicación y ninguno más. Xcode añade a las compilaciones locales
# `get-task-allow`, que deja a cualquier proceso depurar la app: no puede ir en lo que se reparte.
codesign --force --options runtime --timestamp=none --entitlements App/Presto.entitlements --sign "$CERTIFICATE" ${KEYCHAIN:+--keychain} $KEYCHAIN --identifier app.presto.Presto "$APP"
Scripts/comprueba-publicacion.sh "$APP"
built=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
[[ "$built" == "$VERSION" ]] || { echo "La app dice ser la $built" >&2; exit 1; }
if grep -rqF "$HOME/" "$APP"; then echo "La app lleva dentro rutas de $HOME" >&2; exit 1; fi

ditto -c -k --norsrc --keepParent "$APP" "$ZIP"

# Lo que cuenta es que la firma aguante después de descomprimirlo.
ditto -x -k "$ZIP" "$STAGE/descomprimida"
Scripts/comprueba-publicacion.sh "$STAGE/descomprimida/Presto.app"

MANIFEST=$("$SIGNER" sign "$KEY_FILE" "$APP" "$ZIP" CHANGELOG.md "$OUT" "${PRESTO_UPDATE_PREVIOUS_KEY:-}" "${PRESTO_UPDATE_NEW_KEY_FILE:-}")
UPDATE_SIGNER="$SIGNER" Scripts/comprueba-publicacion.sh "$STAGE/descomprimida/Presto.app" "$ZIP" "$MANIFEST"

(cd "$OUT" && shasum -a 256 "Presto-$VERSION.zip" > "Presto-$VERSION.zip.sha256")
echo "Versión:       $VERSION ($(git rev-parse --short HEAD 2>/dev/null || echo 'sin git'))"
echo "Arquitectura:  $(lipo -archs "$APP/Contents/MacOS/Presto")"
echo "macOS mínimo:  $(plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist")"
echo "Tamaño:        $(( $(stat -f %z "$ZIP") / 1024 )) KB el zip, $(du -sk "$APP" | cut -f1) KB la app"
echo "SHA-256:       $(cut -d' ' -f1 "$ZIP.sha256")"
echo "$ZIP"
echo "$MANIFEST"
echo "Upload the three files to the release v$VERSION: the zip, its .sha256 and the .update.json. Without the last one, nobody is offered this version."
