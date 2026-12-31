#!/bin/zsh
# Compila la herramienta del banco en la carpeta indicada, solo si ha cambiado, e imprime su ruta.
# Uso: Scripts/bench/compila.sh CARPETA
set -euo pipefail
AQUI=${0:A:h}
mkdir -p "$1"
BANCO="${1:A}/banco"
if [[ ! -x "$BANCO" || -n "$(find "$AQUI/fuentes" -name '*.swift' -newer "$BANCO")" ]]; then
  swiftc -O -swift-version 5 -o "$BANCO" "$AQUI"/fuentes/*.swift >&2
fi
echo "$BANCO"
