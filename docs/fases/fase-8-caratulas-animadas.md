# Fase 8: carátulas animadas

> **SIN MEDIR: la memoria con una carátula animada a la vista contra el tope de 150 MB.**
> Vienen **encendidas** para poder verlas, no porque ya se haya comprobado que caben. Las cifras de
> este documento se tomaron con el Mac cargado y son solo orientativas. Cómo medirlo bien está en
> [Pendiente de medir](#pendiente-de-medir). Se apagan con `PRESTO_ANIMATED_ARTWORK=0`.

## Qué hay

| Sitio | Qué se mueve |
|---|---|
| Cabecera de álbum y de playlist | La carátula, si Apple tiene su vídeo. Incluye las mezclas personales y lo de la biblioteca que esté en el catálogo |
| Cabecera de artista | La foto apaisada |
| Mezclas personales en Inicio | Solo la que tiene el ratón encima |
| Las demás tarjetas y cuadrículas | Nada (ver «Por qué no todas las tarjetas») |

- La carátula fija se pinta como siempre, sin esperar. El vídeo aparece encima cuando ya tiene un fotograma.
- Sin sonido y en bucle. Hay **un solo vídeo a la vez** en toda la app: al arrancar uno se suelta el anterior.

## Qué ofrece Apple

Comprobado con peticiones de lectura y con el código de la web de Apple Music.

- El catálogo devuelve `editorialVideo` si se pide con `extend=editorialVideo`. No está en la documentación
  pública de la API: Apple podría cambiarlo. Si desaparece, se queda la carátula fija.
- Cada variante trae una lista HLS sin cifrar, con muchas resoluciones: de 360×360 a 2160×2160 en un álbum
  y de 480×270 a 3840×2160 en un artista. Duran entre 5 y 15 segundos.

| Sitio | La web de Apple usa | Presto usa |
|---|---|---|
| Álbum y playlist | `motionDetailSquare`, `motionDetailTall` | `motionDetailSquare`; si falta, `motionSquareVideo1x1` |
| Artista | `motionArtistFullscreen16x9`, `motionArtistWide16x9` | Las mismas, en ese orden |
| Tarjetas | `motionSquareVideo1x1`, `motionTallVideo3x4`, `motionMediumVideo16x9` | El cuadrado, en las mezclas personales |

No se ha comprobado qué variante pide la app Música del Mac; en las capturas de referencia la cabecera de
artista sí es un vídeo.

### Por qué se pide aparte

| Respuesta | Sin vídeos | Con `extend=editorialVideo` | Petición aparte |
|---|---|---|---|
| Álbum | 67.540 B | 72.784 B | 2 KB |
| Artista | 46.563 B | 53.783 B | 1 KB |
| Playlist | 25.507 B | 27.339 B | 1 KB |
| Novedades | 227.760 B | 590.551 B | — |

Aparte, las páginas no engordan ni cambian de clave de caché, sirve para la biblioteca (que sale de SQLite)
y con el interruptor apagado no hay ni una petición de más. Se guarda siete días, o uno si no había vídeo.

## Cuándo se mueve y cuándo no

| Situación | Qué hace |
|---|---|
| Sale de pantalla, o la ventana se oculta o se minimiza | Se para al momento y se suelta a los 2 s |
| Otra app delante | Sigue 10 s, se funde con la carátula fija y se suelta |
| «Reducir movimiento», «Atenuar luces intermitentes» o imágenes animadas desactivadas en Accesibilidad | No se reproduce: solo la carátula fija |
| Modo de bajo consumo | Igual |
| Aviso de poca memoria | Se suelta lo primero de todo y no vuelve en 5 minutos |
| «Modo de datos reducidos» en la red | No se descarga |

## Animación

El fundido, a la ida y a la vuelta, es `withAnimation(.smooth)`, sin duración propia. El vídeo se suelta
cuando el sistema avisa de que ha terminado (`completion`), no con un temporizador. Se puede interrumpir: si
vuelve a hacer falta a medias, sigue por donde iba. Solo cambia la opacidad, sin desplazamientos ni escalados.

## Accesibilidad

| Ajuste o función | Qué se hace | API |
|---|---|---|
| Reducir movimiento | Ningún vídeo | `\.accessibilityReduceMotion` |
| Reproducir automáticamente imágenes animadas | Si está apagado, ningún vídeo | `\.accessibilityPlayAnimatedImages` |
| Atenuar luces intermitentes | Ningún vídeo: no se sabe si alguno tiene destellos | `\.accessibilityDimFlashingLights` |
| Aumentar contraste | El nombre del artista pasa de 3:1 a 7:1 sobre el peor fotograma posible, uno blanco | `\.colorSchemeContrast` |
| VoiceOver | La carátula de álbum o playlist se lee «Carátula de X», con vídeo o sin él. El vídeo está oculto y no recibe el foco ni los clics | `accessibilityLabel`, `accessibilityHidden` |

- macOS no tiene un ajuste propio de reproducción automática de **vídeo**: no aparece en el SDK (en iOS sí
  existe). Se usa el de imágenes animadas, que es el que ofrece SwiftUI.
- El oscurecido detrás del nombre del artista crece con el texto, así que vale con dos líneas o con letra mayor.
- La foto del artista no lleva etiqueta: el nombre va encima y ya se lee como cabecera.
- El movimiento de las mezclas al pasar el ratón no da ninguna información, y el mismo vídeo está en la página
  de la mezcla, a la que se llega con el teclado. No se activa con el foco del teclado.

## Decisiones que protegen la memoria

- **La resolución más pequeña que se ve bien**: cubre al menos el 85 % de los píxeles del hueco y nunca pasa de
  1024×576. En Retina la carátula de 270 puntos usa 486×486 y se ve nítida; la cabecera de artista se
  amplía bastante y queda algo más blanda que la foto fija.
- Un solo reproductor, nada de precargar y soltarlo al dejar de verse.
- `AVPlayer` que vuelve al principio en vez de `AVPlayerLooper`: el segundo volvía a descargar en cada vuelta.

### Por qué no todas las tarjetas

Cada vídeo a la vista ocupó entre 14 y 19 MB en la prueba orientativa. Con cuatro o cinco tarjetas visibles
serían 60–90 MB, y con una canción sonando la app ya está en unos 111. Por eso solo se mueve la del ratón.

## AppKit que queda en mi pieza

| Qué | Dónde | Motivo | Cifra (orientativa) |
|---|---|---|---|
| `NSViewRepresentable` con `AVPlayerLayer` | `AnimatedArtwork.swift`, solo la capa | SwiftUI no tiene equivalente: `VideoPlayer` siempre lleva controles y no se pueden quitar | 18 MB, frente a 20,5 MB con `VideoPlayer` |
| `NSImage` en las carátulas fijas (ya estaba) | `ArtworkView.swift`, `ArtworkPipeline.swift` | Es el tipo que entrega Nuke en macOS; se pinta con `Image(nsImage:)`, de SwiftUI | Sin medir |
| `Color(nsColor: .windowBackgroundColor)` (ya estaba) | `ArtworkView.swift` | Color del sistema para el hueco sin imagen | No procede |

El fundido, los estados, la visibilidad y el ciclo de vida son SwiftUI. Las carátulas fijas no usan vistas
de AppKit. **Nuke** es de terceros: el equivalente de Apple es `AsyncImage`, y no se ha sustituido ni comparado.
Recomendación: decidirlo con una medición de memoria y desplazamiento, no antes.

## Cifras orientativas

Tomadas con otras compilaciones en marcha. **No valen como validación.**

| App real, sin música | App | Decodificador del sistema | Suma |
|---|---|---|---|
| Álbum, apagadas | 36 MB | — | 36 MB |
| Álbum, encendidas (486×486) | 39 MB | 11 MB | 50 MB |
| Artista, apagadas | 38 MB | — | 38 MB |
| Artista, encendidas (1024×576) | 42 MB | 19 MB | 61 MB |

El decodificador es un proceso aparte (`VTDecoderXPCService`): mirar solo la app engaña.

## Pendiente de medir

Con el Mac tranquilo, sin compilaciones ni otras copias de Presto:

- [ ] **Memoria con una canción sonando y la carátula de un álbum y de un artista a la vista, contra 150 MB.**
      Es la que decide si siguen encendidas. `PRESTO_MOTION_CHECK` no reproduce música: hay que sumar
      a mano la app, sus procesos auxiliares y `VTDecoderXPCService` en Monitor de Actividad.
- [ ] Lo mismo sin música, encendidas y apagadas:
      `open -g -n -W build/Build/Products/Release/Presto.app --env PRESTO_MOTION_CHECK=/ruta.json --env PRESTO_ROUTE=album:123 --env PRESTO_ANIMATED_ARTWORK=0`
      (y sin la última variable). Deja un JSON y dos capturas separadas un segundo.
- [ ] Memoria con la tarjeta de una mezcla moviéndose (`PRESTO_ROUTE=home`; simula el ratón encima).
- [ ] Lo que queda ocupado tras soltar el vídeo, después de muchas páginas seguidas.
- [ ] Procesador en reposo y desplazamiento, antes y después: `PRESTO_SELFTEST=1 swift run -c release UIPreview`.
- [ ] `NSImage` y Nuke frente a `AsyncImage`.

## Sin comprobar

- El ratón de verdad sobre una mezcla: se ha probado simulándolo.
- «Reducir movimiento», bajo consumo y otra app delante, activados de verdad en el sistema: la decisión tiene
  pruebas y el bajo consumo está simulado en el autotest, pero no se han cambiado los ajustes del Mac.
- Un álbum o una playlist de la biblioteca animándose en la app real: hay pruebas de que se usa su identificador
  de catálogo, no una captura.
- El fundido, visto en movimiento por una persona.
- VoiceOver de viva voz: se ha leído lo que la app le ofrece, no se ha escuchado.
- Los ajustes de accesibilidad activados de verdad en el sistema, incluido «Aumentar contraste»: hay pruebas de la
  decisión y del cálculo del contraste, no capturas.

## Cómo se prueba

- `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=motion swift run -c release UIPreview`: con un vídeo generado en local,
  comprueba que se mueve, que vuelve a empezar, que se suelta, que un fundido se puede interrumpir y lo que
  encuentra VoiceOver (esto último se salta, avisando, si se está en otro escritorio).
- `swift test`: elección de resolución, cuándo se para, interruptor, caché y de dónde sale cada vídeo.

## Cómo deshacerlo

- Sin tocar código: `PRESTO_ANIMATED_ARTWORK=0`.
- Un solo sitio: quitar la línea `.animatedArtwork(…)` de `DetailPage.swift`, `ArtistPage.swift` o `CardViews.swift`.
- Todo: `git revert` de los commits de `trabajo/fase-8-caratulas`.
