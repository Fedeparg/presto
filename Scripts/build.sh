#!/bin/zsh
# Genera el proyecto, compila Presto y, si hay firma local configurada, vuelve a firmar.
# La última línea que imprime es la ruta de la app.
#
# Uso: Scripts/build.sh [Debug|Release]
#
# No hace falta certificado ni cuenta de desarrollador: sin firma local, la app sale firmada ad hoc.
# Requisitos y firma local, en docs/COMPILAR.md.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-Debug}
[[ "$CONFIG" == (Debug|Release) ]] || { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

# Antes de empezar, lo que falte y cómo arreglarlo: los errores de las herramientas no lo dicen claro.
fail() { print -u2 "✗ $1"; for line in "${@:2}"; do print -u2 "  $line"; done; exit 1; }
[[ $(uname) == Darwin ]] || fail "Presto solo se compila en macOS. / Presto only builds on macOS."
version=$(xcodebuild -version 2>/dev/null | awk 'NR == 1 { print $2 }') || true
if [[ -z "$version" ]]; then
  fail "Falta Xcode, o están elegidas solo las herramientas de línea de órdenes. / Xcode is missing or not selected." \
    "Instala Xcode 27 desde la App Store, ábrelo una vez y ejecuta / Install Xcode 27, open it once and run:" \
    "sudo xcode-select -s /Applications/Xcode.app"
fi
(( ${version%%.*} >= 26 )) || fail "Xcode $version es demasiado antiguo: hace falta Xcode 27. / Xcode $version is too old: Xcode 27 is needed."
(( ${version%%.*} >= 27 )) || print -u2 "Aviso: Presto se desarrolla con Xcode 27; con $version no se ha probado. / Untested with Xcode $version."
command -v xcodegen > /dev/null || fail "Falta XcodeGen, que crea el proyecto de Xcode. / XcodeGen is missing." \
  "Instálalo con Homebrew / Install it with Homebrew:  brew install xcodegen" \
  "Otras formas / Other ways: https://github.com/yonaskolb/XcodeGen"

xcodegen generate --quiet
# En una copia recién creada la carpeta aún no existe y el registro no tendría dónde escribirse.
mkdir -p build
xcodebuild -project Presto.xcodeproj -scheme Presto -configuration "$CONFIG" \
  -derivedDataPath build -skipPackagePluginValidation build \
  | tee build/last-build.log | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" || true
# Si la compilación falla, la app que queda es la de antes: mejor parar que probar algo viejo.
grep -q "BUILD SUCCEEDED" build/last-build.log || { echo "La compilación ha fallado: build/last-build.log / Build failed" >&2; exit 1; }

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
