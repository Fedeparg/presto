#!/bin/zsh
# Mide el arranque, la navegación y la memoria de Presto, y apunta el resultado en
# docs/MEDICIONES.md y docs/mediciones/.
#
# Uso: Scripts/measure.sh --con-mi-cuenta "qué ha cambiado"
#
# Hace tres arranques de la versión Release con una carpeta de datos de prueba, para no
# tocar la caché de verdad: uno sin nada guardado (todo sale de la red) y dos con caché.
# Necesita que Presto tenga ya el permiso de Apple Music. No reproduce nada.
# Lee tu cuenta de Apple Music de verdad, sin cambiar nada en ella: por eso hay que pedirlo con --con-mi-cuenta.
# Con PRESTO_MEASURE_DRY=1 solo imprime el resultado, sin apuntarlo.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${1:-}" == "--con-mi-cuenta" ]] || { sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
LABEL=${2:-sin descripción}

APP=$(Scripts/build.sh Release | tail -1)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

for run in sin-cache con-cache-1 con-cache-2; do
  # -W espera a que la app termine; ella sola sale al acabar el guion.
  open -g -n -W "$APP" --env PRESTO_MEASURE="$WORK/$run.json" --env PRESTO_DATA_DIR="$WORK/data"
  [[ -f "$WORK/$run.json" ]] || { echo "La medición «$run» no ha dejado resultado" >&2; exit 1; }
done

python3 Scripts/measure_report.py "$WORK" "$LABEL"
