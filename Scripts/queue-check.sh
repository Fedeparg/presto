#!/bin/zsh
# Recorre una cola de verdad en la app real y enseña qué ha pasado en cada paso.
#
# Uso: Scripts/queue-check.sh --con-mi-cuenta "play:0,wait:3,tail:15,changes:25" [canciones]
#
# Los saltos y las pausas que se cruzan, con BIEN o MAL en cada caso (acaba con error si hay alguno mal):
#      Scripts/queue-check.sh --con-mi-cuenta saltos
#
# Usa las canciones más recientes del historial (5 si no se dice), de la más antigua a la más nueva: si llega al
# final, el historial queda en el mismo orden. Los pasos están en Sources/AppCore/Measure/QueueCheck.swift. Con el
# Mac silenciado y el volumen de Presto a cero: no suena nada, pero CUENTA COMO UN DISPOSITIVO SONANDO.
# Para una prueba con fundido desde el principio: PRESTO_CROSSFADE=6 (no se guarda en las preferencias).
# Para comparar con esperar a que la canción cargue antes de mandar sonar: PRESTO_PLAY_WAITS=1.
# Con PRESTO_QUEUE_OUT=/ruta.json el informe se deja ahí; con PRESTO_PROFILE=/ruta.txt, el muestreador apunta en
# qué se va el tiempo en los pasos «watch»; con PRESTO_QUEUE_THREADS=/ruta.txt, qué hacía cada hilo de la app en
# cada parón de la ventana; con PRESTO_QUEUE_STALL=20, los parones desde esos milisegundos. El informe dice también
# desde qué hilo se ha tocado el reproductor del sistema y cuánto ha tardado. No apunta nada en docs/.
#
# Para medir parones hace falta la biblioteca ya leída: sin PRESTO_DATA_DIR la carpeta es nueva, y la app está con la
# primera lectura, que cambia el texto de la barra de herramientas y para la ventana por su cuenta. Con
# PRESTO_DATA_DIR=/ruta, una primera pasada con solo "wait:90", que no reproduce nada, la deja lista.
set -euo pipefail
cd "$(dirname "$0")/.."

[[ "${1:-}" == "--con-mi-cuenta" && -n "${2:-}" ]] || { sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
[[ $(osascript -e 'output muted of (get volume settings)') == "true" ]] || { echo "El Mac no está silenciado." >&2; exit 1; }

APP=${PRESTO_APP:-$(Scripts/build.sh Release | tail -1)}
OUT=${PRESTO_QUEUE_OUT:-$(mktemp -d)/queue.json}
rm -f "$OUT"
DATA=${PRESTO_DATA_DIR:-$(mktemp -d)}
ARGS=()
[[ -z "${PRESTO_CROSSFADE:-}" ]] || ARGS=(--args -playback.crossfade "<true/>" -playback.crossfade.seconds "<real>$PRESTO_CROSSFADE</real>")
# Los repintados solo se cuentan si algún paso los enseña.
[[ "$2" == *watch* ]] && BODIES=1 || BODIES=0
open -g -n -W "$APP" --env PRESTO_QUEUE_CHECK="$OUT" --env PRESTO_QUEUE_STEPS="$2" --env PRESTO_QUEUE_SONGS="${3:-5}" \
  --env PRESTO_QUEUE_LIBRARY="${PRESTO_QUEUE_LIBRARY:-0}" --env PRESTO_QUEUE_PERIOD="${PRESTO_QUEUE_PERIOD:-50}" \
  --env PRESTO_DATA_DIR="$DATA" --env PRESTO_ALLOW_LIBRARY_WRITES=0 \
  --env PRESTO_PLAY_WAITS="${PRESTO_PLAY_WAITS:-0}" --env PRESTO_QUEUE_STALL="${PRESTO_QUEUE_STALL:-100}" \
  --env PRESTO_QUEUE_THREADS="${PRESTO_QUEUE_THREADS:-}" \
  --env PRESTO_BODY_COUNT="$BODIES" --env PRESTO_PROFILE="${PRESTO_PROFILE:-}" --env PRESTO_PROFILE_METRICS=queue.watch "${ARGS[@]}"
[[ -f "$OUT" ]] || { echo "La prueba no ha dejado resultado" >&2; exit 1; }
echo "Informe: $OUT"
python3 Scripts/queue_report.py "$OUT"
