#!/bin/zsh
# Genera el proyecto, compila Presto y, si hay firma local configurada, vuelve a firmar.
# Uso: Scripts/build.sh [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-Debug}

xcodegen generate --quiet
xcodebuild -project Presto.xcodeproj -scheme Presto -configuration "$CONFIG" \
  -derivedDataPath build -skipPackagePluginValidation build \
  | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" || true

APP="build/Build/Products/$CONFIG/Presto.app"
[[ -d "$APP" ]] || { echo "No se ha generado $APP" >&2; exit 1; }

# Con firma ad hoc, macOS vuelve a pedir el permiso de Apple Music en cada compilación.
# Un certificado local estable lo evita. Ver Scripts/local-signing.env.example.
if [[ -f Scripts/local-signing.env ]]; then
  source Scripts/local-signing.env
  if [[ -n "${PRESTO_KEYCHAIN:-}" && -n "${PRESTO_KEYCHAIN_PASSWORD_FILE:-}" ]]; then
    security unlock-keychain -p "$(cat "$PRESTO_KEYCHAIN_PASSWORD_FILE")" "$PRESTO_KEYCHAIN"
    codesign --force --sign "$PRESTO_SIGN_IDENTITY" --keychain "$PRESTO_KEYCHAIN" "$APP"
  else
    codesign --force --sign "$PRESTO_SIGN_IDENTITY" "$APP"
  fi
fi
echo "$APP"
