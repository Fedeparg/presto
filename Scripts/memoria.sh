#!/bin/zsh
# Cuánta memoria ocupa la interfaz según se usa, con una biblioteca grande inventada y sin red: al abrir, tras cada
# página, al volver, y dando la misma vuelta varias veces. El método, en docs/fases/fase-10-memoria.md.
#
#   Scripts/memoria.sh [-n] [vueltas] [carpeta] [VAR=valor…]
#
# -n no compila. La ventana se queda aparcada detrás. Deja en la carpeta lo que dicen `footprint`, `vmmap` y `heap`.
setopt extendedglob
root=${0:A:h:h}
package=$root/Packages/PrestoKit
compile=1
[[ $1 == -n ]] && { compile=0; shift; }
rounds=5
[[ $1 == <-> ]] && { rounds=$1; shift; }
output=$root/build/memoria
[[ -n $1 && $1 != *=* ]] && { output=$1; shift; }
mkdir -p $output
if (( compile )); then ( cd $package && swift build -c release --product UIPreview ) || exit 1; fi
products=$(cd $package && swift build -c release --show-bin-path)

app=$root/build/memoria/Memoria.app
if (( compile )) || [[ ! -d $app ]]; then
  rm -rf $app
  mkdir -p $app/Contents/MacOS $app/Contents/Resources
  cp $products/UIPreview $app/Contents/MacOS/Memoria
  for bundle in $products/*.bundle(N); do cp -R $bundle $app/Contents/Resources/; done
  cat > $app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Memoria</string>
<key>CFBundleIdentifier</key><string>app.presto.UIPreview.memoria</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
  codesign --force --sign - $app 2>/dev/null
fi

# El mismo asignador que la app, que se vuelve a abrir con él (`CompactMalloc`).
typeset -a extra=(--env PRESTO_SELFTEST=1 --env PRESTO_SELFTEST_ONLY=memoria --env PRESTO_MEMORY_ROUNDS=$rounds --env PRESTO_MEMORY_OUT=$output --env MallocSpaceEfficient=1)
for pair in "$@"; do extra+=(--env $pair); done
rm -f $output/*.txt(N)
open -g -n -W --stdout $output/memoria.txt --stderr $output/memoria.txt $extra $app
grep -vE '^– SIN|^$' $output/memoria.txt
