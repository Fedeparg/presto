#!/bin/zsh
# Prueba la reproducción dentro de la app real y enseña los tiempos y la memoria.
#
# Uso: Scripts/playback-check.sh --con-mi-cuenta [--prepared [ms] | --lyrics]
#
# Reproduce unos cuatro segundos la canción más reciente del historial de escucha (no añade
# nada nuevo al historial), pausa, reanuda y salta a la mitad. No apunta nada en docs/.
# Usa tu cuenta de Apple Music de verdad y cuenta como un dispositivo sonando: por eso hay que pedirlo.
# Por defecto solo se ejecuta con el Mac silenciado; con PRESTO_ALLOW_SOUND=1 suena de verdad.
set -euo pipefail
cd "$(dirname "$0")/.."

[[ "${1:-}" == "--con-mi-cuenta" ]] || { sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
shift

if [[ "${PRESTO_ALLOW_SOUND:-0}" != "1" ]]; then
  MUTED=$(osascript -e 'output muted of (get volume settings)')
  [[ "$MUTED" == "true" ]] || { echo "El Mac no está silenciado. Siléncialo o usa PRESTO_ALLOW_SOUND=1." >&2; exit 1; }
fi

APP=$(Scripts/build.sh Release | tail -1)
OUT=$(mktemp -d)/playback.json
# Con --prepared [ms], la canción se prepara antes de pulsarla, como con el ratón encima ese
# rato (3000 ms si no se dice). Con pocos milisegundos se pulsa a media preparación.
# Con --lyrics, además abre la letra de la canción que suena y apunta qué llega (no el texto).
HOVER=0
LYRICS=0
[[ "${1:-}" == "--prepared" ]] && HOVER=${2:-3000}
[[ "${1:-}" == "--lyrics" ]] && LYRICS=1
open -g -n -W "$APP" --env PRESTO_PLAYBACK_CHECK="$OUT" --env PRESTO_PLAYBACK_PREPARE="$HOVER" --env PRESTO_PLAYBACK_LYRICS="$LYRICS"
[[ -f "$OUT" ]] || { echo "La prueba no ha dejado resultado" >&2; exit 1; }
python3 - "$OUT" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
def ms(v): return "sin dato" if v is None else f"{v:.0f} ms"
if r.get("prepareMs") is not None or r.get("prepareStallMs") is not None:
    print(f"Preparar con el ratón encima:      {ms(r.get('prepareMs'))} (hilo principal ocupado como mucho {ms(r.get('prepareStallMs'))})")
print(f"Clic → la barra enseña la canción: {ms(r.get('clickToBarMs'))}")
print(f"Clic → suena:                      {ms(r.get('clickToPlayingMs'))}")
print(f"Pausa (lo que ocupa la orden):     {ms(r.get('pauseMs'))}")
print(f"Reanudar → vuelve a sonar:         {ms(r.get('resumeMs'))}")
print(f"Barra tras saltar a la mitad:      {r.get('progressAfterSeek')}")
for key, label in (("memoryBefore", "Memoria antes de reproducir"), ("memoryPlaying", "Memoria sonando")):
    m = r.get(key)
    if m: print(f"{label}: app {m['appMB']:.0f} MB + audio {m['audioServiceMB']:.0f} MB = {m['totalMB']:.0f} MB")
l = r.get("lyrics")
if l: print(f"Letra: {l['kind']}, {l['lines']} líneas; llega en {ms(l.get('loadMs'))}, pintada en {ms(l.get('paintMs'))}; peticiones: {l.get('responses') or 'ninguna (caché)'}; el catálogo dice que tiene letra: {l.get('songHasLyrics')}")
slow = [e for e in r.get("engine", []) if e["ms"] >= 1]
for e in slow: print(f"  {e['name']} {e['detail']}: {e['ms']:.1f} ms")
for note in r.get("notes", []): print("Nota:", note)
if r.get("screenLocked"): print("Aviso: la pantalla estaba bloqueada.")
PY
