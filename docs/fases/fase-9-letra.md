# Fase 9 — La letra: seguimiento, pantalla completa, traducción y pronunciación

Rama `trabajo/fase-9-letra`. Sigue a [fase-8-letra-relleno.md](fase-8-letra-relleno.md): el relleno, el muelle y el brillo no cambian.

## Resumen

- **La letra sigue bien a la canción** en los casos que fallaban: líneas que se pisan, final de una pausa instrumental, y cambio de tamaño de la ventana o del texto.
- **La pantalla completa tiene los controles de Música:** cerrar, minirreproductor, volumen, estrella, «…» y el cambio entre letra y cola.
- **Traducción y pronunciación**, con un botón que solo existe si la letra las trae. **Sin datos reales:** falta verlas con una canción de verdad.
- **El botón de la letra se apaga** cuando se sabe que la canción no tiene.
- **El panel se lee mejor:** menos desenfoque, el color de la carátula de fondo y, en claro, líneas menos tenues.

## Seguimiento

| Antes | Ahora |
| --- | --- |
| Entre dos líneas se quedaba la última en empezar, aunque otra siguiera sonando | Se queda la última en callarse |
| Si el usuario había desplazado, al acabar una pausa instrumental no volvía | Vuelve, como en cualquier cambio de línea |
| Al cambiar el ancho o el tamaño del texto, la línea se iba de sitio hasta la siguiente | Vuelve en cuanto se recoloca |
| Con «Reducir movimiento», el chino y el japonés se encendían de golpe, porque no separan las palabras | Sílaba a sílaba |

## La pantalla completa

| Dónde | Qué hay |
| --- | --- |
| Junto a los semáforos | Cerrar y pasar al minirreproductor |
| Arriba a la derecha | Volumen (y salida de audio, cuando exista) |
| Junto al título | Estrella y «…» |
| Abajo a la derecha | Letra o cola, y a su lado traducción y pronunciación |

- **La carátula** ocupa el 29 % del ancho, y no el 38 %.
- **La línea de progreso** no tiene tirador hasta que se pasa el ratón, se llega con el teclado o se arrastra.
- **Los controles de arriba son accesorios de la barra de título** (`TitlebarControls`). Puestos en el contenido se veían igual, pero los clics se los quedaba la barra (comprobado).
- **Lo de debajo no se alcanza** ni con el teclado ni con VoiceOver (`Covered`): antes, Intro podía reproducir otra canción a ciegas. Desactivarlo no basta con las listas: la barra lateral seguía siendo una parada del tabulador, así que `CoveredFocus` hace que lo rechacen. Al cerrar, el foco vuelve adonde estaba.
- **Ir a una página la cierra:** «Ir al álbum» o «Ir al artista» en «…», ⌘F, ⌘[ o una sección del menú. Si no, la página cambiaría debajo y parecería que no pasa nada.
- **Escape la cierra**, como a los demás paneles.
- **El fondo** es un degradado con los colores de los cuatro cuartos de la carátula, con la luminosidad limitada para que la letra se lea siempre. Mientras se carga la carátula nueva siguen los colores de la anterior. Si no hay, o no se puede cargar, queda negro. Una carátula que llega tarde, de otra canción, no cambia nada.

## El panel

- El desenfoque de las líneas lejanas es el 40 % del de la pantalla completa (`LyricsTuning.panelBlur`).
- De fondo, dos colores de la carátula (el de su mitad de arriba y el de la de abajo), muy rebajados. Con «Reducir transparencia» o «Aumentar contraste», opaco.
- Los botones de la esquina (ampliar, y traducción y pronunciación si las hay) salen con el ratón encima, con el foco del teclado, con VoiceOver o con Control por botón: siempre a la vista tapaban el final de los versos. En el minirreproductor, igual. Las órdenes siguen en el menú Visualización (ampliar, ⇧⌘F).

## Traducción y pronunciación

- **Cómo se piden:** `syllable-lyrics` con `extend=ttmlLocalizations`, `l[lyrics]` (el idioma de la app) y `l[script]` (ese idioma y su alfabeto, `es-Latn`). Llega un solo documento con todo. La clave de la caché cambia: cada letra se pide una vez más.
- **Qué forma tienen:** la de `Tests/LyricsTests/Fixtures/lyrics-syllable-localizations.ttml`, con estructura y tiempos de una respuesta de Apple y texto de relleno. Van en la cabecera, enlazadas a cada línea por su clave, y la pronunciación trae tiempos por sílaba.
- **Cómo se ven:** debajo de cada voz, al 62 % de su tamaño; primero la pronunciación, que se rellena a la vez, y luego la traducción. Lo que solo repite el original no se enseña.
- **Cómo se encienden:** con el botón o en el menú Visualización. Vienen apagadas, y lo elegido vale para todas las canciones, también en el minirreproductor.
- **VoiceOver** lee la línea y su traducción. La pronunciación no: la línea se oiría dos veces.
- **Con «Reducir movimiento»** la pronunciación se enciende entera: el paso palabra a palabra cuenta las del original.

## Si la canción tiene letra

`hasLyrics` viaja del catálogo a la pista (`PlayableTrack`) y de ahí a la barra, al menú y al minirreproductor.

- **La biblioteca local no guarda ese dato.** En esas canciones el botón se ofrece y, si al abrirla no hay letra, se apaga mientras dure la canción.
- **Si el catálogo dice que tiene y al pedirla no está,** también se apaga, y al pausar o reanudar no vuelve.
- Una letra abierta se puede cerrar siempre, aunque la canción siguiente no tenga.
- Las emisoras en directo no la ofrecen.

## Accesibilidad

| Ajuste | Qué cambia |
| --- | --- |
| Modo claro | Las líneas que no suenan, al 45 % en vez del 32: pasan de 2,2:1 a más de 3:1 sobre blanco |
| Letra sin tiempos | Cada línea es un texto, no un botón que no lleva a nada. El tabulador para una vez en la lista, y se recorre con las flechas, RePág, AvPág, Inicio y Fin. El espacio reproduce y pausa, como en toda la app |
| VoiceOver | A pantalla completa empieza por la canción, y título y artista se leen de una vez |

**En oscuro las líneas que no suenan siguen por debajo de 3:1.** Al 32 %, el máximo es 2,7:1 sobre negro puro, y con carátulas rojas se queda en 2,1:1. No se ha tocado porque es el aspecto ya aprobado; al 40 % llegaría a 3:1. «Aumentar contraste» lo sube a 0,65.

## Excepciones de AppKit

Están también en la lista de [fase-8-integracion.md](fase-8-integracion.md).

| Dónde | Para qué |
| --- | --- |
| `Lyrics/TitlebarControls.swift` | `NSTitlebarAccessoryViewController`: SwiftUI no deja poner controles junto a los semáforos |
| `Lyrics/Covered.swift` (`CoveredFocus`) | Quitar el foco a lo tapado y devolverlo: SwiftUI no dice qué lo tiene, y una `List` desactivada lo sigue admitiendo |
| `Lyrics/ArtworkBackdrop.swift` | `NSImage`, para sacar los colores de la carátula |

## Coste

Autotest en Release, en segundo plano, a pantalla completa. Millones de instrucciones por segundo:

| | |
| --- | --- |
| Cantando | 600 a 629 (625 en la fase 8) |
| Letra de prueba en japonés, sin traducir | 734 a 771 |
| La misma, con traducción y pronunciación | 1.091 a 1.124 |
| En pausa, con traducción o sin ella | 0 |

Con las dos encendidas se rellenan dos textos a la vez, y eso es casi todo el aumento.

## Sin comprobar

**31-12-2026:** los dos primeros puntos ya se han visto con una cuenta de verdad: Apple acepta la petición. Está en [fase-9-prueba-real.md](fase-9-prueba-real.md).

- **Una traducción y una pronunciación reales.** Los parámetros son los que documenta el analizador; la petición nueva no se ha hecho contra Apple desde aquí. Si la rechazara (error 400), la letra se pide como antes, sin traducción.
- **`hasLyrics` con canciones de la cuenta.**
- VoiceOver en marcha: se ha leído el árbol de accesibilidad, no se ha escuchado.
- El foco del teclado con la app delante, y la pantalla completa del sistema.
- El movimiento y los colores, a ojo y con música.

## Cómo deshacerlo

- **Desenfoque del panel como antes:** `LyricsTuning.panelBlur = 1`.
- **Dejar de pedir la traducción:** en `LyricsRepository`, quitar `language:` de las dos llamadas a `syllableLyrics`.
- **Una cosa suelta:** cada una es una confirmación; `git log --oneline 3db0822..trabajo/fase-9-letra`.
