#!/bin/zsh
# uso: run.sh <experimento.js> [cdn|apple] ['{"opciones":...}'] [segundos de espera]
D=${0:A:h}; EXP=$1; MODE=${2:-cdn}; OPTS=${3:-'{}'}; WAIT=${4:-90}
LOG=$D/logs/$(basename $EXP .js)-$MODE-$(date +%H%M%S).log; mkdir -p $D/logs
open -g -n $D/Presto.app --args $LOG $D/engine.html $MODE "$OPTS" $D/exp/$EXP
for i in $(seq 1 $WAIT); do grep -q DONE $LOG 2>/dev/null && break; sleep 1; done
grep -q DONE $LOG || { echo "!! sin terminar en $WAIT s"; pkill -f "runner/Presto.app/Contents/MacOS/Presto"; }
cat $LOG
