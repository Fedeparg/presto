#!/bin/zsh
# Comprueba que una app se puede repartir: sin modos de prueba, con runtime reforzado y sin
# get-task-allow. Lo llama Scripts/build.sh --publica.
#
# Uso: Scripts/comprueba-publicacion.sh /ruta/Presto.app
set -euo pipefail
APP=${1:?falta la ruta de la app}
BIN="$APP/Contents/MacOS/Presto"
[[ -f "$BIN" ]] || { echo "No hay ejecutable en $APP" >&2; exit 1; }
fail() { echo "No se puede repartir: $1" >&2; exit 1; }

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

info=$(codesign -dv "$APP" 2>&1)
[[ "$info" == *"flags="*"runtime"* ]] || fail "no tiene el runtime reforzado"
entitlements=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null || true)
[[ "$entitlements" != *get-task-allow* ]] || fail "lleva get-task-allow: cualquier proceso podría depurarla"
codesign --verify --deep --strict "$APP" || fail "la firma no vale"
echo "Lista para repartir: sin variables PRESTO_, con runtime reforzado y sin get-task-allow."
