#!/bin/zsh
# Prueba la edición de la biblioteca contra la cuenta de verdad, dentro de la app real.
#
# Uso: Scripts/edit-check.sh --contra-mi-cuenta
#      Scripts/edit-check.sh --contra-mi-cuenta --con-huella
#      Scripts/edit-check.sh --ensayo                (solo lee: no escribe nada)
#      Scripts/edit-check.sh --limpiar /ruta/edit.state.json
#
# ESCRIBE EN LA CUENTA: crea tres playlists «Prueba Presto …», les añade y quita canciones (en una, más de
# cien a la vez), y añade y quita de la biblioteca un álbum y una playlist de la lista de éxitos que no
# estuvieran. Con --con-huella, también lo que no se puede dejar exactamente igual: marcar una favorita
# (cambia la fecha de la playlist de favoritas) y añadir canciones sueltas (puede quedar un álbum vacío).
# Antes apunta todo lo que hay en la cuenta; al final lo compara y borra lo que sobre y sea de la prueba.
# Nunca quita nada que ya estuviera. Trabaja con una carpeta de datos temporal: la base de datos de la app
# no se toca. No apunta nada en docs/.
#
# Si la app se cierra a medias, --limpiar repite solo la limpieza y la comparación.
set -euo pipefail
cd "$(dirname "$0")/.."

RESUME=""
DRY=0
LASTING=0
case "${1:-}" in
  --contra-mi-cuenta) [[ "${2:-}" == "--con-huella" ]] && LASTING=1 ;;
  --ensayo) DRY=1 ;;
  --limpiar) RESUME=${2:?falta la ruta del .state.json} ;;
  *) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac

APP=$(Scripts/build.sh Release | tail -1)
DIR=$(mktemp -d)
OUT=$DIR/edit.json
open -g -n -W "$APP" --env PRESTO_EDIT_CHECK="$OUT" --env PRESTO_ALLOW_LIBRARY_WRITES=1 --env PRESTO_DATA_DIR="$DIR/data" --env PRESTO_EDIT_CHECK_RESUME="$RESUME" --env PRESTO_EDIT_CHECK_DRY="$DRY" --env PRESTO_EDIT_CHECK_LASTING="$LASTING" --env PRESTO_EDIT_CHECK_REPAIR="${PRESTO_EDIT_CHECK_REPAIR:-0}"
rm -rf "$DIR/data"
[[ -f "$OUT" ]] || { echo "La prueba no ha dejado resultado" >&2; exit 1; }
echo "Informe: $OUT"
echo "Estado (para --limpiar): ${OUT%.json}.state.json"
python3 - "$OUT" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
def ms(v): return "   —  " if v is None else f"{v:6.0f}"
print("ok  local  envío  visible  paso")
for s in r["steps"]:
    print(f"{'sí' if s['ok'] else 'NO'}  {ms(s.get('localMs'))} {ms(s.get('sendMs'))} {ms(s.get('settleMs'))}   {s['name']}")
    if s["detail"]: print(f"{'':27}{s['detail']}")
    for q in s["requests"]: print(f"{'':27}→ {q}")
    for n in s["notices"]: print(f"{'':27}aviso: {n}")
for f in r["findings"]: print("Hallazgo:", f)
for n in r["notes"]: print("Nota:", n)
for c in r["cleanup"]: print("Limpieza:", c)
print("Cuenta antes:  ", r.get("before"))
print("Cuenta después:", r.get("after"))
print("Base local antes y después:", r.get("localBefore"), r.get("localAfter"))
print("RESTAURADA:", {True: "sí", False: "NO", None: "sin comprobar"}[r.get("restored")], *r.get("leftovers", []))
if r.get("screenLocked"): print("Aviso: la pantalla estaba bloqueada.")
PY
