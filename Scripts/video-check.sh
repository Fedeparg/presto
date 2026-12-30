#!/bin/zsh
# Prueba los videoclips dentro de la app real y enseña los tiempos, la calidad y la memoria.
#
# Uso: Scripts/video-check.sh --con-mi-cuenta [número de catálogo o de biblioteca]
#
# Abre un videoclip (sin número, el primero de la biblioteca) sin volumen y con escucha privada, para no
# entrar en el historial. Comprueba que avanza, salta y pausa; cierra la ventana y mide lo que queda.
#
# CUENTA COMO UN DISPOSITIVO SONANDO. Apple limita cuántos pueden sonar a la vez con una cuenta y responde
# con el error 3062: no la lances con otras pruebas de reproducción en marcha ni varias veces seguidas.
# Presto se pone delante durante algo más de un minuto: sin ventana a la vista no hay vídeo que medir. No
# apunta nada en docs/.
set -euo pipefail
cd "$(dirname "$0")/.."

[[ "${1:-}" == "--con-mi-cuenta" ]] || { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
[[ $(osascript -e 'output muted of (get volume settings)') == "true" ]] || { echo "El Mac no está silenciado." >&2; exit 1; }

APP=$(Scripts/build.sh Release | tail -1)
OUT=$(mktemp -d)/video.json
open -n -W "$APP" --env PRESTO_VIDEO_CHECK="$OUT" --env PRESTO_VIDEO_ID="${2:-}" --env PRESTO_ALLOW_LIBRARY_WRITES=0
[[ -f "$OUT" ]] || { echo "La prueba no ha dejado resultado" >&2; exit 1; }
python3 - "$OUT" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
def n(key, unit=""): v = r.get(key); return "sin dato" if v is None else f"{v:.0f}{unit}"
print("Clic → ventana:", n("clickToWindowMs", " ms"), "· clic → avanza:", n("clickToPlayingMs", " ms"))
print(f"Imagen: {r.get('width')}×{r.get('height')} · fotogramas {r.get('frames')}, perdidos {r.get('droppedFrames')}")
print("Avanza en 3 s:", r.get("advanced"), "· tras saltar a", n("middle", " s"), "→", n("afterSeek", " s"))
for key, label in (("before", "antes"), ("playing", "con el vídeo"), ("paused", "en pausa"), ("closed10s", "cerrada, 10 s"), ("closed30s", "cerrada, 30 s")):
    m = r.get(key)
    if m: print(f"Memoria {label}: app {m['appMB']:.0f} MB + web {m['webMB']:.0f} MB = {m['appMB'] + m['webMB']:.0f} MB")
print("Motor suelto al cerrar:", r.get("isReleased"))
for note in r.get("notes", []): print("Nota:", note)
PY
