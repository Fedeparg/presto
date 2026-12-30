#!/bin/zsh
# Comprueba el banco contra verdades conocidas: grabaciones inventadas y una app testigo que tarda,
# gasta y ocupa lo que se le dice. No abre ninguna app ajena, pero la testigo enseña su ventana varias veces.
# Uso: Scripts/bench/prueba.sh [--sin-ventanas | --con-captura]
#   --sin-ventanas  solo el analizador, con grabaciones inventadas: no abre nada
#   --con-captura   además graba la ventana de la app testigo (pide el permiso de grabación ya dado)
set -euo pipefail
AQUI=${0:A:h}
W=$(mktemp -d)
BANCO=$("$AQUI/compila.sh" "$W")
FICHERO_PID="$W/abierta"
limpia() {
  if [[ -f "$FICHERO_PID" ]]; then
    local pid=$(sed -n 1p "$FICHERO_PID")
    [[ "$(ps -o comm= -p "$pid" 2>/dev/null)" == "$(sed -n 2p "$FICHERO_PID")" ]] && kill "$pid" || true
  fi
  rm -rf "$W"
}
trap limpia EXIT
"$BANCO" prueba-analizador --carpeta "$W"
[[ "${1:-}" == --sin-ventanas ]] && exit 0

T="$W/BancoTestigo.app"
mkdir -p "$T/Contents/MacOS"
swiftc -O -swift-version 5 -o "$T/Contents/MacOS/BancoTestigo" "$AQUI/testigo.swift"
plutil -create xml1 "$T/Contents/Info.plist"
for kv in CFBundleIdentifier=banco.testigo CFBundleExecutable=BancoTestigo CFBundleName=BancoTestigo \
  CFBundlePackageType=APPL CFBundleShortVersionString=1 CFBundleVersion=1; do
  plutil -insert ${kv%%=*} -string ${kv#*=} "$T/Contents/Info.plist"
done

fallos=0
comprueba() { # nombre valor minimo maximo
  if (( $2 >= $3 && $2 <= $4 )); then echo "bien $1: $2 (entre $3 y $4)"; else echo "MAL  $1: $2 (entre $3 y $4)"; (( ++fallos )); fi
}
saca() { plutil -extract "$2" raw -o - "$1" 2>/dev/null || echo -1; }

# El primer arranque de una app recién compilada es más lento (el sistema comprueba su firma): no cuenta.
for retraso in 0 0 1000; do
  "$BANCO" perfil --app "$T" --env TESTIGO_RETRASO_MS=$retraso --env TESTIGO_TRABAJO_MS=2000 --salida "$W/p"
  "$BANCO" arranque --perfil "$W/p" --fichero-pid "$FICHERO_PID" --salida "$W/arranque-$retraso.json"
  sleep 1
done
v0=$(saca "$W/arranque-0.json" arranque.ventanaMs) v1=$(saca "$W/arranque-1000.json" arranque.ventanaMs)
comprueba "un segundo de retraso en la ventana (ms de más)" $(( v1 - v0 )) 800 1300
comprueba "dos segundos de trabajo tras la ventana (ms hasta asentarse)" $(( $(saca "$W/arranque-1000.json" arranque.asentadaMs) - v1 )) 1700 2600
comprueba "procesador gastado (s)" $(saca "$W/arranque-1000.json" arranque.cpuHastaAsentarseS) 1.7 2.6

"$BANCO" perfil --app "$T" --env TESTIGO_MB=200 --env TESTIGO_CPU=20 --env TESTIGO_HIJO=1 --salida "$W/p"
"$BANCO" reposo --perfil "$W/p" --recien 3 --reposo 10 --delante no --fichero-pid "$FICHERO_PID" --salida "$W/reposo.json"
comprueba "200 MB reservados" $(saca "$W/reposo.json" "memoria.recién abierta.principal") 200 240
comprueba "20 % de procesador" $(saca "$W/reposo.json" fases.1.cpuPrincipal) 17 24
comprueba "la app y su hijo" $(saca "$W/reposo.json" "memoria.recién abierta.procesos") 2 9

if [[ "${1:-}" == --con-captura ]]; then
  "$BANCO" perfil --app "$T" --env TESTIGO_RESPUESTA_MS=250 --env TESTIGO_DURACION_MS=500 --salida "$W/p"
  open -g -n "$T" --env TESTIGO_RESPUESTA_MS=250 --env TESTIGO_DURACION_MS=500
  sleep 2
  pid=$(pgrep -f "$T/Contents/MacOS/BancoTestigo" | head -1)
  printf '%s\n%s\n' "$pid" "$(ps -o comm= -p "$pid")" > "$FICHERO_PID"
  for i in 1 2 3 4 5; do
    "$BANCO" latencia --perfil "$W/p" --accion prueba --disparo senal --salida "$W/l.json"
    comprueba "empieza a cambiar a los 250 ms" $(saca "$W/l.json" resultado.primerCambioMs) 235 305
    comprueba "acaba a los 750 ms" $(saca "$W/l.json" resultado.estableMs) 735 805
  done
fi
(( fallos == 0 )) && echo "Todo bien" || { echo "$fallos comprobaciones mal" >&2; exit 1; }
