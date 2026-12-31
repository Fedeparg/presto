#!/bin/zsh
# Hace todas las capturas del README, en segundo plano: ni pide el foco ni tapa la pantalla.
#
# Uso: Scripts/screenshots.sh [en|es|all] [filtro]
#      Scripts/screenshots.sh en album     solo las capturas en inglés que contengan «album»
#
# Salen de UIPreview, la interfaz con datos de mentira, con el catálogo inventado y las carátulas
# dibujadas de `Showcase`: ni red, ni cuenta, ni una sola imagen de terceros.
#
# El cristal sale con el control de Ajustes del Sistema en medio, sea cual sea el de este Mac: así no
# dependen de quién las haga.
#
# Las guarda en docs/assets/capturas/<idioma>/<pantalla>-<light|dark>.png. Los originales, a doble
# densidad, quedan en build/screenshots/.
set -euo pipefail
cd "$(dirname "$0")/.."

LANGUAGES=(en es)
case "${1:-all}" in
  en|es) LANGUAGES=($1) ;;
  all) ;;
  *) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
FILTER=${2:-}

SIZE=1440x900
# Ancho en píxeles de lo que va al repositorio: la principal se ve a todo el ancho del README y las
# demás a la mitad. Al doble de lo que ocupan se ven nítidas
# y el repositorio no engorda.
HERO_WIDTH=1800
WIDTH=1200

# Pantalla y variables que la preparan. La principal es la primera. Las que se ven igual en claro y en
# oscuro llevan ONLY=dark y salen una vez.
SHOTS=(
  "home          PRESTO_ROUTE=home"
  "album         PRESTO_ROUTE=album:0"
  "artist        PRESTO_ROUTE=artist:0"
  "search        PRESTO_ROUTE=search PRESTO_SEARCH=night"
  "library       PRESTO_ROUTE=library-albums"
  "lyrics        PRESTO_ROUTE=album:0 PRESTO_PLAYER_PANEL=lyrics"
  "lyrics-full   PRESTO_ROUTE=album:0 PRESTO_PLAYER_PANEL=lyrics-full ONLY=dark"
  "queue         PRESTO_ROUTE=playlist:0 PRESTO_PLAYER_PANEL=queue"
  "mini          PRESTO_MINI=1 PRESTO_MINI_PANEL=lyrics ONLY=dark"
  # La de Ajustes sale bien, pero el sistema titula esa ventana con el nombre del ejecutable («UIPreviewPublica
  # Settings»): hay que resolverlo antes de publicarla.
  # "settings      PRESTO_SETTINGS=1"
)

echo "Compilando UIPreview…"
mkdir -p build/screenshots
swift build --package-path Packages/PrestoKit -c release --product UIPreview > build/screenshots/build.log 2>&1 || {
  tail -40 build/screenshots/build.log >&2
  exit 1
}
BIN=$(swift build --package-path Packages/PrestoKit -c release --show-bin-path)
# Con nombre propio: las preferencias van con el nombre del ejecutable y así no se mezclan con las de
# otra copia. Tiene que seguir en su carpeta, donde están los textos traducidos.
APP="$BIN/UIPreviewPublica"
cp -f "$BIN/UIPreview" "$APP"
trap 'rm -f "$APP"' EXIT

failures=0
for language in $LANGUAGES; do
  raw="build/screenshots/$language" out="docs/assets/capturas/$language"
  mkdir -p "$raw" "$out"
  for shot in $SHOTS; do
    parts=(${=shot})
    name=$parts[1]
    [[ -z "$FILTER" || "$name" == *"$FILTER"* ]] || continue
    for appearance in light dark; do
      [[ "$shot" != *ONLY=* || "$shot" == *ONLY=$appearance* ]] || continue
      file="$name-$appearance.png"
      rm -f "$raw/$file"
      # Un proceso por captura: acaba solo al guardarla. A veces la ventana no llega a pintarse a la
      # primera con el Mac cargado, así que se intenta dos veces.
      for attempt in 1 2; do
        env $parts[2,-1] PRESTO_PREVIEW_ARTWORK=generated PRESTO_LYRICS=word PRESTO_APPEARANCE=$appearance \
          PRESTO_SNAPSHOT="$PWD/$raw/$file" PRESTO_SNAPSHOT_SIZE=$SIZE \
          "$APP" -AppleLanguages "($language)" -AppleLocale "$language" -NSGlassTintAmount 0.5 > /dev/null 2>> "$raw/errors.log" && break
      done
      if [[ ! -s "$raw/$file" ]]; then
        echo "  $language/$file: no ha salido (ver $raw/errors.log)" >&2
        failures=$((failures + 1))
        continue
      fi
      target=$([[ $name == home ]] && echo $HERO_WIDTH || echo $WIDTH)
      width=$(sips -g pixelWidth "$raw/$file" | awk '/pixelWidth/ { print $2 }')
      if (( width > target )); then sips --resampleWidth $target "$raw/$file" --out "$out/$file" > /dev/null; else cp "$raw/$file" "$out/$file"; fi
      echo "  $language/$file: ${width} px"
    done
  done
done
(( failures == 0 )) || { echo "Faltan $failures capturas" >&2; exit 1; }
echo "Capturas en docs/assets/capturas ($(du -sh docs/assets/capturas | cut -f1 | tr -d ' '))"
