#!/bin/zsh
# Comprueba que una app no lleva nada que impida repartirla: ni modos de prueba, ni rutas de quien la
# compiló, ni más permiso especial que el de la ubicación, y con runtime reforzado. Lo llama Scripts/build.sh --publica.
# Lo que se reparte es el zip de Scripts/release.sh, que añade las licencias y la firma.
#
# Uso: Scripts/comprueba-publicacion.sh /ruta/Presto.app [<zip> <signed file>]
#
# With the zip and its .update.json it also checks that an installed copy would accept them. UPDATE_SIGNER says where the
# program that checks it is; Scripts/release.sh compiles it.
set -euo pipefail
APP=${1:?falta la ruta de la app}
BIN="$APP/Contents/MacOS/Presto"
[[ -f "$BIN" ]] || { echo "No hay ejecutable en $APP" >&2; exit 1; }
fail() { echo "No se puede repartir: $1" >&2; exit 1; }

# Presto is for Macs with Apple silicon. One without this would take the place of an app that works.
archs=$(lipo -archs "$BIN") || fail "its processor cannot be read"
[[ " $archs " == *" arm64 "* ]] || fail "it is not made for Apple silicon, only for: $archs"

# Los nombres de variables de prueba que queden. Sin «grep -q»: cortaría la tubería antes de tiempo y,
# con pipefail, un hallazgo pasaría por limpio.
found=$(strings -a "$BIN" | { grep -o 'PRESTO_[A-Z_]*' || true; } | sort -u)
[[ -z "$found" ]] || fail "el ejecutable todavía nombra: ${found//$'\n'/ }"
# Swift no guarda como texto los de 15 letras o menos (PRESTO_ROUTE, PRESTO_PROFILE…): los monta en
# registros con números. «strings» no los ve, así que se buscan en el código desensamblado.
short=$(otool -arch all -tv "$BIN" | awk '
  /mov[ \t]+x[0-9]+, #0x5250$/ { step = 1; next }
  step == 1 && /#0x5345, lsl #16/ { step = 2; next }
  step == 2 && /#0x4f54, lsl #32/ { step = 3; next }
  step == 3 && /#0x[0-9a-f]*5f, lsl #48/ { found++ }
  /[$]0x[0-9a-f][0-9a-f]5f4f5453455250/ { found++ }
  { step = 0 }
  END { print found + 0 }')
(( short == 0 )) || fail "el ejecutable monta $short veces un nombre corto PRESTO_…"
# Si la pantalla está bloqueada solo lo preguntan esos mismos modos de prueba.
locked=$(strings -a "$BIN" | { grep -c 'CGSSessionScreenIsLocked' || true; })
(( locked == 0 )) || fail "el ejecutable todavía pregunta si la pantalla está bloqueada"
# El diagnóstico de capas (LayerTrace) intercepta un método privado de QuartzCore.
layers=$(strings -a "$BIN" | { grep -c '_didCommitLayer' || true; })
(( layers == 0 )) || fail "el ejecutable todavía intercepta un método privado de QuartzCore"
# Lo que las pruebas cambian en las vistas (el ratón encima, sin animaciones…) aquí es fijo: nada lo puede poner.
hooks=$(nm "$BIN" 2>/dev/null | { grep -cE '12UIAutomationO[0-9]+(simulatesHover|ignoresOcclusion|disablesAnimations|acceptsGesturesWhileInactive|openSettings|settingsDisplayHeight).*vsZ$' || true; })
(( hooks == 0 )) || fail "el ejecutable todavía deja que una prueba cambie cómo se portan las vistas"

# La carpeta personal de quien compila lleva su nombre de usuario. En toda la app, no solo en el ejecutable.
paths=$(LC_ALL=C grep -rlaE '/Users/[^/]+/' "$APP" || true)
[[ -z "$paths" ]] || fail "lleva rutas de una carpeta personal en: ${paths//$'\n'/ }"

# Antes que lo demás: de una firma rota no vale nada de lo que diga.
codesign --verify --deep --strict "$APP" || fail "la firma no vale"
info=$(codesign -dv "$APP" 2>&1)
[[ "$info" == *"flags="*"runtime"* ]] || fail "no tiene el runtime reforzado"
# Presto solo necesita el de la ubicación: sin él, con el runtime reforzado, macOS la niega sin preguntar. Los hay que
# deshacen el runtime reforzado: get-task-allow deja que cualquier proceso la depure, y otros, que se le cargue código
# ajeno. Por eso tiene que llevar ese, y nada más.
entitlements=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null) || fail "no se pueden leer sus permisos (entitlements)"
LOCATION=com.apple.security.personal-information.location
keys=$(print -r -- "$entitlements" | { grep -o '<key>[^<]*' || true; } | sed 's/<key>//')
[[ -n "$keys" ]] || fail "le falta el permiso de la ubicación ($LOCATION)"
[[ "$keys" == "$LOCATION" ]] || fail "lleva permisos especiales: ${keys//$'\n'/ }"
# Updates are only looked for on GitHub, over HTTPS. Without an exception here, macOS itself blocks anything else.
plutil -extract NSAppTransportSecurity raw "$APP/Contents/Info.plist" > /dev/null 2>&1 && fail "allows connections without encryption (NSAppTransportSecurity)"
server=$(strings -a "$BIN" | { grep -c 'http://127\.0\.0\.1' || true; })
(( server == 0 )) || fail "it can still look for updates on a server of this Mac"

if (( $# > 1 )); then
  (( $# == 3 )) || fail "the zip and its signed file go together"
  [[ -x "${UPDATE_SIGNER:-}" ]] || fail "UPDATE_SIGNER does not say where UpdateSigner is"
  key=$(plutil -extract PrestoUpdateKey raw "$APP/Contents/Info.plist" 2>/dev/null || true)
  [[ -n "$key" ]] || fail "it has no public key for updates: this version could not update itself (docs/UPDATES.md)"
  "$UPDATE_SIGNER" verify "$APP" "$2" "$3" "${PRESTO_UPDATE_PREVIOUS_KEY:-}" || fail "an installed copy would reject this update"
fi
[[ $# == 1 ]] || {
  # What macOS remembers when somebody gives access to Apple Music. If it changes, it asks again.
  certificate=$(tr 'A-F' 'a-f' < "${0:A:h}/release-certificate") || fail "Scripts/release-certificate is missing"
  requirement=$(codesign -d -r- "$APP" 2>/dev/null)
  [[ "$requirement" == "designated => identifier \"app.presto.Presto\" and certificate leaf = H\"$certificate\"" ]] || fail "it is not signed with the certificate of the published versions: $requirement"
}
echo "Comprobada: sin variables PRESTO_, sin rutas personales, sin más permiso especial que el de la ubicación y con runtime reforzado. Para repartir, el zip de Scripts/release.sh."
