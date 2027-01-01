#!/bin/zsh
# Si la interfaz va a la velocidad de la pantalla: desplazarse por Inicio, Álbumes y una playlist de mil canciones, y
# abrir un álbum y volver. Con datos de mentira: sin red, sin cuenta y sin sonido.
#
#   Scripts/fluidez.sh                 compila en Release y mide con la ventana aparcada detrás (unos 4 minutos)
#   Scripts/fluidez.sh --delante       lo mismo con la ventana delante: es la cifra buena. No hay que tocar el Mac
#   Scripts/fluidez.sh --corto         una sola vuelta (con --delante, alrededor de un minuto y medio)
#   Scripts/fluidez.sh --variantes     lo repite sin vídeos, sin carátulas y sin cristal, para ver qué pesa cada cosa
#   Scripts/fluidez.sh --sin-compilar  usa lo que ya está compilado
#   Scripts/fluidez.sh --casos inicio,albumes,playlist,canciones,abrir
#
# Deja el texto y las cifras (JSON) en build/fluidez. Método y resultados, en docs/fases/fase-10-fluidez.md.
set -eu
root=${0:A:h:h}
package=$root/Packages/PrestoKit
output=$root/build/fluidez
front=0 variants=0 compile=1 cases="" rounds=3
while (( $# )); do
  case $1 in
    --delante) front=1 ;;
    --corto) rounds=1 ;;
    --variantes) variants=1 ;;
    --sin-compilar) compile=0 ;;
    --casos) shift; cases=$1 ;;
    *) sed -n '2,13p' $0; exit 2 ;;
  esac
  shift
done
mkdir -p $output
if (( compile )); then ( cd $package && swift build -c release --product UIPreview --jobs 4 ) || exit 1; fi
products=$(cd $package && swift build -c release --show-bin-path)

# Con nombre propio, para no compartir preferencias con otra copia. Dentro de un .app: un ejecutable suelto no siempre
# consigue ponerse delante.
app=$output/Fluidez.app
rm -rf $app
mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp $products/UIPreview $app/Contents/MacOS/Fluidez
for bundle in $products/*.bundle(N); do cp -R $bundle $app/Contents/Resources/; done
cat > $app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Fluidez</string>
<key>CFBundleIdentifier</key><string>app.presto.UIPreview.fluidez</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - $app 2>/dev/null

run() { # nombre VAR=valor…
  local name=$1; shift
  local text=$output/$name.txt
  local -a extra=(--env PRESTO_SELFTEST=1 --env PRESTO_SELFTEST_ONLY=fluidez --env PRESTO_FLUID_ROUNDS=$rounds --env PRESTO_FLUID_JSON=$output/$name.json)
  [[ -n $cases ]] && extra+=(--env PRESTO_FLUID_CASES=$cases)
  for pair in "$@"; do extra+=(--env $pair); done
  rm -f $text $output/$name.json
  if (( front )); then
    open -n -W --stdout $text --stderr $text $extra --env PRESTO_SELFTEST_FRONT=1 $app
  else
    open -g -n -W --stdout $text --stderr $text $extra $app
  fi
  print "== $name"
  grep -vE '^✓|^– SIN|^$' $text || true
}

run entero
if (( variants )); then
  run sin-videos PRESTO_FLUID_MOTION=0
  run sin-caratulas PRESTO_FLUID_MOTION=0 PRESTO_FLUID_COVERS=0
  run sin-cristal PRESTO_FLAT_GLASS=1
fi
print "En $output"
