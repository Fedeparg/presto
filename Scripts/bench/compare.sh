#!/bin/zsh
# Compara dos apps de Mac desde fuera: arranque, memoria y gasto en reposo.
# El método, las definiciones y los límites están en docs/COMPARATIVA.md.
set -euo pipefail
AQUI=${0:A:h}

ayuda() {
  cat <<'FIN'
Uso: Scripts/bench/compare.sh --a RUTA.app --b RUTA.app [opciones]

Por cada app (cambia «a» por «b»):
  --a RUTA.app            la app
  --a-nombre TEXTO        cómo llamarla en el informe (por defecto, el del fichero)
  --a-id IDENTIFICADOR    identificador de paquete (por defecto, el de la app)
  --a-env VAR=valor       variable de entorno al abrirla; se puede repetir
  --a-arg ARGUMENTO       argumento al abrirla; se puede repetir
  --a-ayudantes REGEX     servicios del sistema que se le suman, por nombre del ejecutable

Medida:
  --reps N                rondas de arranque (10)
  --reps-reposo N         rondas de memoria y reposo (5)
  --solo arranque|reposo  hace solo una de las dos partes
  --reposo-frio S         segundos que la app lleva cerrada antes de un arranque en frío (120)
  --reposo S              duración de cada fase de reposo (60)
  --max-asentar S         espera máxima a que se asiente el procesador al arrancar (30)
  --umbral-asentar PCT    % de un núcleo por debajo del cual está asentada (10)
  --umbral-resto N        núcleos ocupados por el resto del Mac que contaminan una pasada (1)
  --vigilar REGEX         otros servicios que se enseñan sin sumarlos
  --sin-delante           no pone ninguna app delante (no mide el reposo en primer plano)
  --tras-reiniciar        un solo arranque de cada app, recién encendido el Mac
  --primero a|b           cuál empieza la primera ronda (a)
  --salida CARPETA        dónde dejar los JSON y resumen.md (build/comparativa/FECHA)
  --aunque-no-valga       sigue aunque el Mac no esté en condiciones (para ensayar)
  --plan                  dice qué haría y cuánto tarda, sin abrir nada

OJO: abre y cierra las dos apps una y otra vez durante toda la medida, y sus ventanas pueden salir
encima de lo que estés haciendo. Lánzalo solo cuando nadie vaya a usar el Mac.

Ninguna de las dos apps puede estar abierta al empezar. El banco solo cierra lo que abre.
FIN
}

typeset -A ruta nombre id ayudantes
typeset -a env_a env_b arg_a arg_b
REPS=10 REPS_REPOSO=5 SOLO="" FRIO=120 REPOSO=60 MAX_ASENTAR=30 UMBRAL_ASENTAR=10 UMBRAL_RESTO=1
VIGILAR="" DELANTE=si REINICIO=no PRIMERO=a SALIDA="" PLAN=no FORZAR=no
while (( $# )); do
  case $1 in
    -h|--help|--ayuda) ayuda; exit 0 ;;
    --sin-delante) DELANTE=no; shift; continue ;;
    --tras-reiniciar) REINICIO=si; shift; continue ;;
    --plan) PLAN=si; shift; continue ;;
    --aunque-no-valga) FORZAR=si; shift; continue ;;
  esac
  (( $# >= 2 )) || { echo "Falta el valor de $1" >&2; exit 2; }
  case $1 in
    --a|--b) ruta[${1#--}]=$2 ;;
    --[ab]-nombre) nombre[${1[3]}]=$2 ;;
    --[ab]-id) id[${1[3]}]=$2 ;;
    --[ab]-ayudantes) ayudantes[${1[3]}]=$2 ;;
    --a-env) env_a+=("$2") ;;
    --b-env) env_b+=("$2") ;;
    --a-arg) arg_a+=("$2") ;;
    --b-arg) arg_b+=("$2") ;;
    --reps) REPS=$2 ;;
    --reps-reposo) REPS_REPOSO=$2 ;;
    --solo) SOLO=$2 ;;
    --reposo-frio) FRIO=$2 ;;
    --reposo) REPOSO=$2 ;;
    --max-asentar) MAX_ASENTAR=$2 ;;
    --umbral-asentar) UMBRAL_ASENTAR=$2 ;;
    --umbral-resto) UMBRAL_RESTO=$2 ;;
    --vigilar) VIGILAR=$2 ;;
    --primero) PRIMERO=$2 ;;
    --salida) SALIDA=$2 ;;
    *) echo "Opción desconocida: $1 (mira --ayuda)" >&2; exit 2 ;;
  esac
  shift 2
done
[[ -n "${ruta[a]:-}" && -n "${ruta[b]:-}" ]] || { ayuda >&2; exit 2; }
[[ $PRIMERO == [ab] && ( -z $SOLO || $SOLO == arranque || $SOLO == reposo ) ]] || { ayuda >&2; exit 2; }

# Estimación: cada arranque son unos 8 s con apertura, asentado y cierre; el frío manda.
RECIEN=10
[[ $DELANTE == si ]] && FASES=3 || FASES=2
SEG=0
[[ $SOLO != reposo ]] && (( SEG += REPS * (FRIO > 40 ? FRIO + 20 : 60) ))
[[ $SOLO != arranque ]] && (( SEG += REPS_REPOSO * 2 * (RECIEN + FASES * REPOSO + 15) ))
[[ $REINICIO == si ]] && SEG=60
if [[ $PLAN == si ]]; then
  echo "a: ${ruta[a]}  env: ${env_a[*]:-ninguna}"
  echo "b: ${ruta[b]}  env: ${env_b[*]:-ninguna}"
  echo "Unos $(( SEG / 60 + 1 )) minutos. No se ha abierto nada."
  exit 0
fi

SALIDA=${SALIDA:-$AQUI/../../build/comparativa/$(date +%Y%m%d-%H%M%S)}
mkdir -p "$SALIDA"
SALIDA=${SALIDA:A}
[[ -z "$(print -l "$SALIDA"/*.json(N))" ]] || { echo "$SALIDA ya tiene pasadas: usa otra carpeta" >&2; exit 2; }
BANCO=$("$AQUI/compila.sh" "$SALIDA/.herramienta")
FICHERO_PID="$SALIDA/.abierta"

# Los servicios de cada lista se enseñan en las dos apps, aunque solo se sumen a la suya.
VIGILADOS=${(j:|:)${(@)${(@v)ayudantes}:#}}
[[ -n $VIGILAR ]] && VIGILADOS=${VIGILADOS:+$VIGILADOS|}$VIGILAR
for k in a b; do
  typeset -a extra=()
  lista_env=env_$k lista_arg=arg_$k
  for v in "${(@P)lista_env}"; do [[ -n $v ]] && extra+=(--env "$v"); done
  for v in "${(@P)lista_arg}"; do [[ -n $v ]] && extra+=(--arg "$v"); done
  "$BANCO" perfil --clave $k --app "${ruta[$k]}" --nombre "${nombre[$k]:-}" --id "${id[$k]:-}" \
    --ayudantes "${ayudantes[$k]:-}" --vigilados "$VIGILADOS" "${extra[@]}" --salida "$SALIDA/.perfil-$k"
  "$BANCO" libre --perfil "$SALIDA/.perfil-$k"
done

"$BANCO" condiciones --umbral-resto $UMBRAL_RESTO || {
  [[ $FORZAR == si ]] || { echo "Arréglalo, o repite con --aunque-no-valga para ensayar." >&2; exit 8; }
}

# Si se corta a medias, cierra la app que el banco tuviera abierta, y solo esa.
limpia() {
  [[ -f "$FICHERO_PID" ]] || return 0
  local pid=$(sed -n 1p "$FICHERO_PID") ejecutable=$(sed -n 2p "$FICHERO_PID")
  [[ "$(ps -o comm= -p "$pid" 2>/dev/null)" == "$ejecutable" ]] && kill -TERM "$pid" 2>/dev/null
  rm -f "$FICHERO_PID"
}
trap limpia EXIT
trap 'exit 130' INT TERM HUP
# Que la pantalla no se apague a mitad. Acaba con este guion y no cambia ningún ajuste.
caffeinate -d -i -w $$ &!

typeset -A cerrada
cerrada[a]=$SECONDS cerrada[b]=$SECONDS
comun=(--fichero-pid "$FICHERO_PID" --max-asentar $MAX_ASENTAR --umbral-asentar $UMBRAL_ASENTAR --umbral-resto $UMBRAL_RESTO)

# Que una pasada no salga (la app no arranca) se apunta y se sigue; cualquier otro fallo para todo.
pasada() { "$BANCO" "$@" || { local c=$?; (( c == 4 )) && echo "  pasada perdida" || exit $c; } }

arranque() { # app tipo ronda
  local k=$1 tipo=$2 r=$3
  pasada arranque --perfil "$SALIDA/.perfil-$k" --tipo $tipo --ronda $r --cerrada $(( SECONDS - cerrada[$k] )) \
    "${comun[@]}" --salida "$SALIDA/$(printf 'arranque-%s-%02d-%s.json' $tipo $r $k)"
  cerrada[$k]=$SECONDS
}
orden_de() { # ronda: alterna quién va primero, para que ninguna se quede siempre con el mejor sitio
  local otro=b; [[ $PRIMERO == b ]] && otro=a
  (( $1 % 2 )) && echo $PRIMERO $otro || echo $otro $PRIMERO
}

if [[ $REINICIO == si ]]; then
  for k in $(orden_de 1); do arranque $k reinicio 1; done
else
  if [[ $SOLO != reposo ]]; then
    for (( r = 1; r <= REPS; r++ )); do
      echo "Arranque, ronda $r de $REPS"
      for k in $(orden_de $r); do
        espera=$(( FRIO - (SECONDS - cerrada[$k]) ))
        (( espera > 0 )) && sleep $espera
        arranque $k frio $r
        sleep 3
        arranque $k caliente $r
      done
    done
  fi
  if [[ $SOLO != arranque ]]; then
    for (( r = 1; r <= REPS_REPOSO; r++ )); do
      echo "Memoria y reposo, ronda $r de $REPS_REPOSO"
      for k in $(orden_de $r); do
        pasada reposo --perfil "$SALIDA/.perfil-$k" --ronda $r --reposo $REPOSO --recien $RECIEN \
          --delante $DELANTE "${comun[@]}" --salida "$SALIDA/$(printf 'reposo-%02d-%s.json' $r $k)"
        sleep 3
      done
    done
  fi
fi
"$BANCO" informe --carpeta "$SALIDA"
echo "$SALIDA/resumen.md"
