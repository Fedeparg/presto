#!/bin/zsh
# Averigua con la cuenta de verdad qué llamadas de la API funcionan, antes de escribir la función
# que las usaría. Lo aprendido está en docs/API-SIN-DOCUMENTAR.md.
#
# Uso: Scripts/api-probe.sh --ensayo [partes]            (solo lee: no escribe nada)
#      Scripts/api-probe.sh --contra-mi-cuenta [partes]
#      Scripts/api-probe.sh --limpiar /ruta/probe.state.json
#      Scripts/api-probe.sh --lecturas /ruta/lista.json   (solo GET: guarda cada respuesta entera)
#
# La lista es [{"name": "portada", "path": "/v1/me/recommendations", "query": {"name": "listen-now"}}].
# Las respuestas llevan datos de la cuenta: no las saques de su carpeta.
#
# Partes, separadas por comas (todas, si no se dicen): emisora, creditos, rutas, sugerir-menos,
# video, carpetas, carpetas-anidadas, fijados.
#
# ESCRIBE EN LA CUENTA: crea carpetas y playlists «Prueba Presto …», fija y desfija una de ellas,
# añade y quita un vídeo de las listas de éxitos que no estuviera, y marca y desmarca «Sugerir menos»
# en una canción, un álbum y una playlist que no lo estuvieran. Antes apunta todo lo que hay en la cuenta; al final lo compara y
# borra lo que sobre y sea de la prueba. Nunca cambia nada que ya estuviera. No reproduce nada.
#
# PRESTO_PROBE_OUT=/carpeta guarda ahí el informe (si no, en una temporal). PRESTO_PROBE_APP=/ruta.app
# usa una app ya compilada. El .state.json lleva identificadores de la cuenta: no lo compartas.
set -euo pipefail
cd "$(dirname "$0")/.."

RESUME=""
READ=""
DRY=0
WRITES=1
ONLY=${2:-}
case "${1:-}" in
  --contra-mi-cuenta) ;;
  --ensayo) DRY=1; WRITES=0 ;;
  --lecturas) DRY=1; WRITES=0; READ=${2:?falta la lista}; ONLY="" ;;
  --limpiar) RESUME=${2:?falta la ruta del .state.json}; ONLY="" ;;
  *) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac

APP=${PRESTO_PROBE_APP:-$(Scripts/build.sh Release | tail -1)}
DIR=${PRESTO_PROBE_OUT:-$(mktemp -d)}
mkdir -p "$DIR"
chmod 700 "$DIR"
OUT=$DIR/probe.json
[[ ! -e "$OUT" ]] || { echo "Ya hay un informe en $OUT: usa otra carpeta" >&2; exit 1; }
DATA=$(mktemp -d)
open -g -n -W "$APP" --env PRESTO_API_PROBE="$OUT" --env PRESTO_API_PROBE_GET="$READ" --env PRESTO_API_PROBE_DRY="$DRY" --env PRESTO_API_PROBE_ONLY="$ONLY" --env PRESTO_API_PROBE_RESUME="$RESUME" --env PRESTO_ALLOW_LIBRARY_WRITES="$WRITES" --env PRESTO_DATA_DIR="$DATA"
rm -rf "$DATA"
[[ -f "$OUT" ]] || { echo "La sonda no ha dejado resultado" >&2; exit 1; }
echo "Informe: $OUT"
if [[ -n "$READ" ]]; then
  python3 -c '
import json, sys
r = json.load(open(sys.argv[1]))
if isinstance(r, dict): sys.exit("\n".join(r["notes"]))
for x in r: print(x["status"], "%6.0f ms %8d B comprimidos %9d B" % (x["milliseconds"], x["wireBytes"], x["bytes"]), x["name"])' "$OUT"
  exit
fi
echo "Estado (para --limpiar): ${OUT%.json}.state.json"
python3 - "$OUT" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
def ms(v): return "    —" if v is None else f"{v:5.0f}"
print("cód.  tarda  se ve  llamada")
for c in r["calls"]:
    settle = " nunca" if c.get("neverSettled") else ms(c.get("settleMs"))
    print(f"{c['status']:4}  {ms(c['milliseconds'])}  {settle}  [{c['area']}] {c['note']}")
    print(f"{'':21}{c['method']} {c['path']}{'' if c['usesUserToken'] else '  (sin token de usuario)'}")
    if c.get("body"): print(f"{'':21}{c['body']}")
    if c.get("error"): print(f"{'':21}error: {c['error']}")
for f in r["findings"]: print("Hallazgo:", f)
for n in r["notes"]: print("Nota:", n)
for c in r["cleanup"]: print("Limpieza:", c)
print("Cuenta antes:  ", r.get("before"))
print("Cuenta después:", r.get("after"))
if r.get("traces"): print("Aún contesta por su identificador:", r["traces"])
print("RESTAURADA:", {True: "sí", False: "NO", None: "sin comprobar"}[r.get("restored")], *r.get("leftovers", []))
PY
