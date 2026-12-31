#!/bin/zsh
# Genera el proyecto, compila Presto y, si hay firma local configurada, vuelve a firmar.
# La última línea que imprime es la ruta de la app.
#
# Uso: Scripts/build.sh [Debug|Release] [--publica]
#
# Sin --publica es la de desarrollo: lleva los modos de prueba y de medida (variables PRESTO_*).
# Con --publica es la que se puede repartir: sin esos modos, con runtime reforzado, sin más
# permiso especial que el de la ubicación (App/Presto.entitlements) ni rutas de este Mac. Siempre Release y en build/publica, para no confundirla
# con la otra. Al terminar se comprueba que es así. Lo que se reparte es el zip de Scripts/release.sh,
# que parte de ella.
#
# No hace falta certificado ni cuenta de desarrollador: sin firma local, la app sale firmada ad hoc.
# Requisitos y firma local, en docs/COMPILAR.md.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=""
PUBLICA=0
for arg in "$@"; do
  # Nada se ignora: un «--publico» mal escrito dejaría una app de desarrollo creyendo que no.
  case "$arg" in
    Debug|Release) CONFIG=$arg ;;
    --publica) PUBLICA=1 ;;
    *) echo "No entiendo «$arg» / Unknown argument. Uso: Scripts/build.sh [Debug|Release] [--publica]" >&2; exit 2 ;;
  esac
done

DERIVED=build
XCODE_SETTINGS=()
SIGN_OPTIONS=(--entitlements App/Presto.entitlements)
if (( PUBLICA )); then
  [[ "$CONFIG" != Debug ]] || { echo "La de publicación es siempre Release" >&2; exit 2; }
  CONFIG=Release
  DERIVED=build/publica
  # Por la línea de órdenes porque es lo único que llega a los targets del paquete: lo que se ponga
  # en project.yml se queda en el de la app, que no tiene nada que condicionar.
  XCODE_SETTINGS=(
    -clonedSourcePackagesDirPath build/SourcePackages
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) PRESTO_PUBLICA'
    ENABLE_HARDENED_RUNTIME=YES
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
  )
  SIGN_OPTIONS+=(--options runtime)
fi
CONFIG=${CONFIG:-Debug}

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
mkdir -p "$DERIVED"
xcodebuild -project Presto.xcodeproj -scheme Presto -configuration "$CONFIG" \
  -derivedDataPath "$DERIVED" -skipPackagePluginValidation "${XCODE_SETTINGS[@]}" build \
  | tee "$DERIVED/last-build.log" | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" || true
# Si la compilación falla, la app que queda es la de antes: mejor parar que probar algo viejo.
grep -q "BUILD SUCCEEDED" "$DERIVED/last-build.log" || { echo "La compilación ha fallado: $DERIVED/last-build.log / Build failed" >&2; exit 1; }

APP="$DERIVED/Build/Products/$CONFIG/Presto.app"
[[ -d "$APP" ]] || { echo "No se ha generado $APP" >&2; exit 1; }

# La tabla de depuración guarda la ruta de cada archivo compilado, con el nombre de usuario dentro. Antes
# de firmar: después rompería la firma. El .dSYM, que va aparte, sigue valiendo para leer un informe de fallo.
# Su aviso de que la firma deja de valer sobra: se firma justo debajo.
if (( PUBLICA )); then
  strip -S "$APP/Contents/MacOS/Presto" 2> /dev/null || fail "No se ha podido quitar la tabla de depuración. / Could not strip the debug map."
fi

# Con firma ad hoc, macOS vuelve a pedir el permiso de Apple Music en cada compilación.
# Un certificado local estable lo evita. Ver Scripts/local-signing.env.example.
SIGNED=0
if [[ -f Scripts/local-signing.env ]]; then
  source Scripts/local-signing.env
  if [[ -n "${PRESTO_KEYCHAIN:-}" && -n "${PRESTO_KEYCHAIN_PASSWORD_FILE:-}" ]]; then
    security unlock-keychain -p "$(cat "$PRESTO_KEYCHAIN_PASSWORD_FILE")" "$PRESTO_KEYCHAIN"
    codesign --force "${SIGN_OPTIONS[@]}" --sign "$PRESTO_SIGN_IDENTITY" --keychain "$PRESTO_KEYCHAIN" "$APP"
  else
    codesign --force "${SIGN_OPTIONS[@]}" --sign "$PRESTO_SIGN_IDENTITY" "$APP"
  fi
  SIGNED=1
fi
if (( PUBLICA )); then
  # Con firma ad hoc Xcode desactiva el runtime reforzado aunque se le pida: hay que firmar otra vez.
  (( SIGNED )) || codesign --force "${SIGN_OPTIONS[@]}" --sign - "$APP"
  Scripts/comprueba-publicacion.sh "$APP" >&2
fi
echo "$APP"
