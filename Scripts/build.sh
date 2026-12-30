#!/bin/zsh
# Genera el proyecto, compila Presto y, si hay firma local configurada, vuelve a firmar.
# Uso: Scripts/build.sh [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-Debug}

xcodegen generate --quiet
# En una copia recién creada la carpeta aún no existe y el registro no tendría dónde escribirse.
mkdir -p build
xcodebuild -project Presto.xcodeproj -scheme Presto -configuration "$CONFIG" \
  -derivedDataPath build -skipPackagePluginValidation build \
  | tee build/last-build.log | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" || true
# Si la compilación falla, la app que queda es la de antes: mejor parar que probar algo viejo.
grep -q "BUILD SUCCEEDED" build/last-build.log || { echo "La compilación ha fallado" >&2; exit 1; }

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
