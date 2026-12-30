# Fase 8: carátulas animadas

> Encendidas y todas a la vez por decisión del usuario («que se anime todo y luego vemos»). En Inicio, con música y
> cinco mezclas moviéndose, cuestan unos **51 MB más** que apagadas (30-12-2026, app real). El tope de 150 MB lo ha
> retirado el usuario ese mismo día: se mide y se ajusta, pero no bloquea. Se apagan con `PRESTO_ANIMATED_ARTWORK=0`.

## Qué hay

| Sitio | Qué se mueve |
|---|---|
| Cabecera de álbum y de playlist | La carátula, si Apple tiene su vídeo. Incluye las mezclas personales y lo de la biblioteca que esté en el catálogo |
| Cabecera de artista | La foto apaisada |
| Tarjetas de mezclas personales (`pl.pm-…`) | Todas las que estén a la vista, a la vez, en cualquier fila, con imagen cuadrada o vertical, y también si están guardadas en la biblioteca |
| Las demás tarjetas y cuadrículas | Nada: ver «Qué no se mueve» |

- La carátula fija se pinta como siempre, sin esperar. El vídeo aparece encima cuando ya tiene un fotograma.
- Sin sonido y en bucle.
- Máximo **ocho vídeos a la vez** (`MotionSettings.maximumVideos`), como salvaguarda contra una página con
  decenas. En Inicio se ven cuatro o cinco. Los que no quepan se quedan con la carátula fija y
  hacen cola: el hueco es para el que más tiempo lleva esperando sin dejar de verse. Pasar a otra app vacía la cola.
- **Solo en primer plano.**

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
| Tarjetas | `motionSquareVideo1x1`, `motionTallVideo3x4`, `motionMediumVideo16x9` | En las mezclas personales, el cuadrado, o `motionTallVideo3x4` si la imagen de la tarjeta es vertical |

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
| Otra app delante | Frena en unos 0,4 s hasta pararse. Si a los 5 s sigue así, se funde con la carátula fija y se suelta |
| Se vuelve a Presto | Sigue por donde iba, aunque se hubiera soltado, y arranca igual de suave. Si se va otra vez antes de que se vea el primer fotograma, el punto se conserva |
| La carátula vuelve a verse tras desplazarse | Igual si solo se había apartado un poco; si la página ya la había desmontado, empieza de nuevo |
| «Reducir movimiento», «Atenuar luces intermitentes» o imágenes animadas desactivadas en Accesibilidad | No se reproduce: solo la carátula fija |
| Modo de bajo consumo | Igual |
| Aviso de poca memoria | Se suelta lo primero de todo y no vuelve en 5 minutos |
| «Modo de datos reducidos» en la red | No se descarga |

## Animación

`PRESTO_MOTION_BRAKE` elige cómo se para una carátula al pasar a otra app, para compararlo a ojo:

| Modo | Al irse | Al volver |
|---|---|---|
| `rate` (por defecto) | El vídeo pierde velocidad hasta pararse, en unos 0,4 s | Gana velocidad hasta la normal |
| `fade` | Se funde con la carátula fija y, cuando ya no se ve, se para | Se funde con el vídeo donde se quedó |
| `cut` | Se para en seco en el fotograma que haya | Sigue a velocidad normal |

Los tres paran solo con otra app delante, sueltan el vídeo a los 5 s y no dejan nada en marcha en reposo.

### Frenar un vídeo no es frenar un gráfico

La app Tiempo dibuja sus animaciones: a cualquier velocidad tiene un fotograma para cada instante. Un vídeo solo tiene los
que trae, y `AVPlayer` no inventa otros: a un décimo de velocidad, uno de 30 por segundo enseña 3 y se ve a saltos.
Lo señaló el usuario, y las medidas le dan la razón.

Fotogramas por segundo de 105 vídeos de Apple (`FRAME-RATE` de su lista HLS): los 60 de playlist, a 30 (55) o 25 (5); los 38
de álbum, a 30 (15), 29,97 (15), 24 (4) o 23,976 (4); los 7 de artista, entre 23,976 y 30. En una mezcla no se ha leído la
lista: en pantalla cambia unas 3 veces cada 100 ms, lo propio de 30.

La rampa está entera en `MotionRamp`: duración, curva, mínimo de fotogramas por segundo y tamaño del paso.

- **Curva**: `UnitCurve.easeIn`, que cae despacio al principio y rápido al final. La de antes (`.easeOut`) hacía lo contrario
  y pasaba la mayor parte del tiempo donde faltan fotogramas.
- **Corte**: se para en cuanto el siguiente fotograma tardaría más de 1/12 de segundo. Seguir bajando no se vería, o se
  vería como un salto.
- **Arranque**: el camino contrario, empezando ya en una velocidad que dé al menos 12 fotogramas por segundo (0,4 a 30; 0,5 a 24).
- **Duración**: 0,6 s hasta cero, de los que el corte deja unos 0,4. Con 1 s, a 24 fotogramas por segundo, quedan
  dos por debajo del mínimo; con 0,4 s solo hay cinco en total, pocos para notar que frena.

Fotogramas nuevos en cada tramo de 100 ms, medidos con `AVPlayerItemVideoOutput` y vídeos de Apple (una pasada de tres; las
otras dos son parecidas):

| | Rampa anterior, 1 s | Rampa nueva |
|---|---|---|
| Frenar, álbum a 30 | 3 2 2 1 2 0 1 0 0 0 | 4 2 3 1 1 |
| Frenar, artista a 23,976 | 2 2 1 1 1 1 0 0 0 0 | 4 2 1 2 |
| Arrancar, álbum | 0 0 1 0 1 1 2 2 2 3 | 1 2 2 3 3 3 3 3 3 3 |
| Arrancar, artista | 1 0 0 0 1 1 1 2 1 2 | 1 2 2 2 3 2 3 2 2 3 |
| Mayor hueco al frenar (9 pasadas) | de 127 a 268 ms | de 59 a 79 ms |
| Mayor hueco al arrancar (9 pasadas) | de 123 a 374 ms | de 55 a 59 ms |

Con la app real, cinco mezclas en Inicio y pasando de verdad al Finder y de vuelta, unas 150 capturas por segundo de la
ventana dan lo mismo: 64 ms de hueco máximo al frenar y 72 al arrancar.

**Por defecto, `rate`.** Es lo que pidió el usuario, frena de forma apreciable y en las capturas no salta. `fade` tarda unos 0,7 s
y cambia el dibujo de todas las tarjetas cada vez que se cambia de app: a medio fundido se ve doble, porque el vídeo y la
carátula fija no coinciden. `cut` es correcto, pero no frena. Juzgado con capturas y tiempos: **falta que
alguien lo mire en movimiento**.

Si algún vídeo no admite velocidades intermedias (`canPlaySlowForward`), usa el fundido. Los tres de Apple probados sí.

### Por qué no se interpolan fotogramas

Mezclar cada par de fotogramas permitiría frenar más despacio. Se descarta:

- `AVVideoComposition` no actúa sobre estos vídeos: con la lista HLS de un álbum, el compositor no se llama ni una vez.
- Con un fichero local sí, y pasar cada fotograma por la app sube su procesador de 17 a 71 ms por segundo y su memoria de 15 a
  25 MB, por vídeo. Es una mezcla mínima, en un programa aparte y con el Mac cargado.
- Hacerlo a mano exigiría sacar los fotogramas del reproductor y pintarlos la app, siempre, para medio segundo al cambiar
  de app. Y mezclar no es interpolar: se vería doble, como el fundido.

El fundido con la carátula fija, a la ida y a la vuelta, es `withAnimation(.smooth)`, sin duración propia. El vídeo
se suelta cuando el sistema avisa de que ha terminado (`completion`). Solo cambia la opacidad.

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

## Decisiones que protegen la memoria

- **La resolución más pequeña que se ve bien**: cubre al menos el 85 % del ancho y del alto del hueco y nunca pasa
  de 1024×576. En Retina la carátula de 270 puntos usa 486×486 y se ve nítida; la cabecera de artista se
  amplía bastante y queda algo más blanda que la foto fija.
- Solo lo que está a la vista, nada de precargar y soltarlo al dejar de verse.
- `AVPlayer` que vuelve al principio en vez de `AVPlayerLooper`: el segundo volvía a descargar en cada vuelta.

### Qué no se mueve

Las tarjetas normales de álbumes y playlists, en Inicio, Novedades, la biblioteca y la búsqueda. Está por decidir: ver el apartado siguiente.

## Animar también las tarjetas normales

Sin implementar. Datos del 30-12-2026, con peticiones de solo lectura; los tamaños «comprimidos» son con `zlib`.

**Cuántas tienen vídeo**

| Dónde | Playlists | Álbumes |
|---|---|---|
| Inicio (sin contar mezclas) | 35 de 38 | 12 de 115 |
| Novedades | 123 de 126 | 24 de 100 |
| Biblioteca | 16 de 20 de Apple | 75 de 737 |

Casi todas las playlists de Apple y uno de cada diez álbumes, más en Novedades.

**Cómo saberlo**

| Forma | Qué cuesta |
|---|---|
| `extend=editorialVideo` en la página | Novedades, de 228 a 591 KB (50 → 124 comprimidos), y hay que añadirlo también a `fields`, o no llega. Artista, de 92 a 115 KB (20 → 25). Búsqueda, de 140 a 168 KB (31 → 37). Inicio, unos 100 KB más sobre 257: es una estimación, no se ha pedido. Lo paga el primer pintado, y no sirve para la biblioteca, que sale de SQLite |
| Una petición aparte con `ids=` | La API la admite para álbumes y playlists de catálogo, hasta **100 por petición** (con 101 responde 400, «Too Many Ids»). Solo devuelve los que tienen vídeo: el que falta, no lo tiene. 100 álbumes, 23 KB (3,5 comprimidos) en 325 ms; 25 playlists, 48 KB (11) en 405 ms; 12 playlists, 22 KB (5) en 271 ms |

**Recomendación: la petición aparte**, una para los álbumes y otra para las playlists a la vista, después del primer pintado y
guardando la respuesta de cada una como ya se hace. El primer pintado no cambia; el vídeo aparecería unos 300-400 ms
después, más lo que tarde en cargar. En red son unos 10 KB comprimidos por pantalla la primera vez y nada durante una semana.

**Lo que hay que saber antes de decidir:** con el tope de ocho no se moverían todas. En Inicio cinco sitios son de las mezclas y
quedan tres; en Novedades las playlists a la vista los llenan. Se vería una fila con unas moviéndose y otras no. Cada vídeo
más son unos 10 MB: Inicio subiría unos 30. La alternativa barata es mover las normales solo con el ratón encima: un vídeo
más como mucho, y no parece arbitrario.

**Qué habría que tocar** (unas 200 líneas con pruebas): la petición por `ids` en `EditorialVideo.swift`; en
`MotionVideoRepository`, juntar las que se piden a la vez y apuntar las que no vuelven como «sin vídeo»; y rellenar
`MediaCard.motion`, que ya existe, en los mapeadores. La tarjeta no cambia, salvo que se elija «solo con el ratón».

## AppKit que queda en mi pieza

| Qué | Dónde | Motivo | Cifra (orientativa) |
|---|---|---|---|
| `NSViewRepresentable` con `AVPlayerLayer` | `AnimatedArtwork.swift`, solo la capa | SwiftUI no tiene equivalente: `VideoPlayer` siempre lleva controles y no se pueden quitar | 18 MB, frente a 20,5 MB con `VideoPlayer` |
| `NSImage` en las carátulas fijas (ya estaba) | `ArtworkView.swift`, `ArtworkPipeline.swift` | Es el tipo que entrega Nuke en macOS; se pinta con `Image(nsImage:)`, de SwiftUI | Sin medir |
| `Color(nsColor: .windowBackgroundColor)` (ya estaba) | `ArtworkView.swift` | Color del sistema para el hueco sin imagen | No procede |

El fundido, los estados, la visibilidad y el ciclo de vida son SwiftUI. Las carátulas fijas no usan vistas
de AppKit. **Nuke** es de terceros: el equivalente de Apple es `AsyncImage`, y no se ha sustituido ni comparado.
Recomendación: decidirlo con una medición de memoria y desplazamiento, no antes.

## Memoria

App real el 30-12-2026, con la canción más reciente del historial sonando. Una pasada por caso y con otras compilaciones en
marcha. El decodificador es un proceso del sistema (`VTDecoderXPCService`): mirar solo la app engaña.

| MB | App | Decodificador | App + decodificador | Audio |
|---|---|---|---|---|
| Inicio, 5 mezclas (456×456) | 57 | 39 | **96** | 69 |
| Inicio, apagadas | 45 | 0 | 45 | 64 |
| Álbum (486×486) | 41 | 11 | **52** | 68 |
| Álbum, apagadas | 38 | 0 | 38 | 76 |
| Artista (1024×576) | 45 | 20 | **65** | 144 |
| Artista, apagadas | 40 | 0 | 40 | 57 |

- Cada vídeo cuesta unos 10 MB en Inicio, 14 en un álbum y 25 en un artista.
- **Se suelta:** 8 s después de salir de la página el decodificador queda en 3-4 MB, y la app entre 46 y 53, frente a 44-49 con
  las carátulas apagadas.
- **Lo de la biblioteca también se anima**, sin música: un álbum guardado, 38 MB la app y 10 el decodificador; una playlist
  guardada, 41 y 10.
- El proceso de audio va por su cuenta (de 57 a 144 MB, también con las carátulas apagadas hasta 88): no sirve para comparar.
- **Peor caso, sin medir:** ocho vídeos a 14 MB serían unos 112 MB, y a los 10 de Inicio, unos 80. En Inicio se ven cinco.

En la interfaz de prueba, con cuatro vídeos en Inicio (orientativo): 92 MB la app y 32 el decodificador si solo se prueba esto;
137 y 34 al final del autotest entero.
Un programa con un solo reproductor gastaba 18 MB a 486×486 y 30 a 1024×576.

## Pendiente de medir

La medición se lanza desde la carpeta del proyecto, con `Scripts/build.sh Release` ya hecho y el Mac silenciado, y se cierra sola:

```
open -n -W build/Build/Products/Release/Presto.app --env PRESTO_ROUTE=home --env PRESTO_MOTION_PLAY=1 --env PRESTO_MOTION_CHECK=/tmp/inicio.json
```

1. [ ] Repetir la tabla con el Mac tranquilo y varias pasadas. Con música, **una sola copia de Presto a la vez**: el 30-12-2026 Apple
   rechazó reproducciones por exceso de dispositivos simultáneos mientras se hacían varias pruebas con la misma cuenta.
2. [ ] Lo que queda ocupado después de muchas páginas seguidas.
3. [ ] Procesador en reposo y desplazamiento en Inicio, antes y después.
4. [ ] `NSImage` y Nuke frente a `AsyncImage`.

## Sin comprobar

- **El acabado del frenado en movimiento.** Se han visto capturas muy seguidas y tiempos, no la animación. Decide el usuario.
- Con otra ventana de Presto delante, la principal también deja de estar activa y debería frenar igual.
- Una mezcla en una fila normal o con imagen vertical, en la app real: en la cuenta probada no hay ninguna.
- «Reducir movimiento», bajo consumo, «Aumentar contraste» y los demás ajustes activados de verdad en el sistema.
- «Atenuar luces intermitentes» encendido en el sistema: las pruebas comprueban que se lee ese ajuste y no otro, y que
  si vale verdadero no hay vídeo.
- VoiceOver de viva voz: se ha leído lo que la app le ofrece, no se ha escuchado.
- Un álbum o una playlist de la biblioteca animándose en la app real: hay pruebas de que se usa su identificador
  de catálogo, no una captura.
- «Modo de datos reducidos»: se le pide al sistema que no descargue, sin prueba automática.

## Cómo se prueba

- `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=motion swift run -c release UIPreview`: con un vídeo generado en local,
  comprueba que se mueve, que vuelve a empezar, que se suelta, que un fundido se puede interrumpir y lo que
  encuentra VoiceOver (esto último se salta, avisando, si se está en otro escritorio).
- `swift test`: elección de resolución, cuándo se para, interruptor, caché y de dónde sale cada vídeo,
  lectura de una lista HLS inventada, frenado, y que los ajustes del sistema lleguen a una carátula montada en una
  ventana que nunca se enseña. 8 de las pruebas del paquete se saltan siempre: 7 que
  preguntan a Apple de verdad y `fullCache`, de SQLite.
- `PRESTO_MOTION_SWITCH=1` con `PRESTO_MOTION_CHECK=/ruta.json`: en la app real, pasa al Finder y vuelve con cada modo, minimiza
  y oculta, y deja las capturas en una carpeta al lado. **Pone ventanas delante.**

## Cómo deshacerlo

- Sin tocar código: `PRESTO_ANIMATED_ARTWORK=0`.
- Un solo sitio: quitar la línea `.animatedArtwork(…)` de `DetailPage.swift`, `ArtistPage.swift` o `CardViews.swift`.
- Todo: `git revert` de los commits de `trabajo/fase-8-caratulas`.

## Cambios tras la verificación

Tercera ronda, tras una segunda verificación independiente:

- **Un vídeo podía acelerar con la app detrás**, si se volvía y se iba tan seguido que la tarea de acelerar aún no había empezado.
- **Se perdía por dónde iba** al irse otra vez antes del primer fotograma.
- **Se podía perder un sitio de los ocho** si un arranque interrumpía a otro y no encontraba vídeo.
- Los huecos se dan por orden de llegada.
- Las mezclas se mueven en cualquier fila. Las verticales no se movían porque su rama de la tarjeta no llevaba el modificador; el
  vídeo no llega con la página, se pide igual que el de las demás.
- Rampa rediseñada y tres modos de frenado.
- Pruebas de la capa que cambia de reproductor, de la ventana tapada (del aviso del sistema al vídeo parado) y de la lectura de
  «Atenuar luces intermitentes».
- Decía que saber qué tarjetas tienen vídeo exigía una petición por cada una: no es así.

Primera ronda.

Pedidos por el usuario:

- Se mueven a la vez todas las mezclas a la vista, y no solo la del ratón. El límite pasa de uno a ocho vídeos.
- Solo en primer plano, con frenado y arranque suaves. Antes seguían 10 s con otra app delante.

Fallos que encontró un verificador independiente:

- **El aviso de bajo consumo se perdía** si llegaba sin ninguna carátula animada en pantalla. Lo escuchaba la vista;
  ahora, `MotionSettings`.
- **Nada probaba que los ajustes del sistema llegaran a la decisión.** Ahora se leen en un solo sitio
  (`EnvironmentValues.motionAccessibility`) y hay pruebas con la vista montada. El autotest manda el aviso de energía
  real en vez de llamar a la función.
- **Un vídeo sin imagen podía quedarse cargado** si la espera de 15 s se interrumpía y se reanudaba.
- El vídeo tapaba el borde de la carátula: ahora va por encima.
- Faltaban aquí las medidas menos favorables, y las cifras por vídeo no cuadraban entre sí.
