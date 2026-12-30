# Fase 8: carátulas animadas

> **SIN MEDIR: la memoria con carátulas animadas a la vista y música sonando, contra el tope de 150 MB.**
> Vienen **encendidas y todas a la vez** por decisión del usuario («que se anime todo y luego vemos»), no
> porque se haya comprobado que caben. Las cifras de este documento se tomaron con el Mac cargado y son solo
> orientativas; con ellas, **Inicio con música es el caso con más riesgo de pasarse**. Cómo medirlo está en
> [Pendiente de medir](#pendiente-de-medir). Se apagan con `PRESTO_ANIMATED_ARTWORK=0`.

## Qué hay

| Sitio | Qué se mueve |
|---|---|
| Cabecera de álbum y de playlist | La carátula, si Apple tiene su vídeo. Incluye las mezclas personales y lo de la biblioteca que esté en el catálogo |
| Cabecera de artista | La foto apaisada |
| Mezclas personales en Inicio | Todas las que estén a la vista, a la vez |
| Las demás tarjetas y cuadrículas | Nada: ver «Qué no se mueve» |

- La carátula fija se pinta como siempre, sin esperar. El vídeo aparece encima cuando ya tiene un fotograma.
- Sin sonido y en bucle.
- Máximo **ocho vídeos a la vez** (`MotionSettings.maximumVideos`), como salvaguarda contra una página con
  decenas. En Inicio se ven cuatro o cinco. Los que no quepan se quedan con la carátula fija hasta que haya sitio.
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
| Otra app delante | Frena en 1 s hasta pararse. Si a los 5 s sigue así, se funde con la carátula fija y se suelta |
| Se vuelve a Presto | Sigue por donde iba, aunque se hubiera soltado, y arranca en 1 s, igual de suave |
| La carátula vuelve a verse tras desplazarse | Igual si solo se había apartado un poco; si la página ya la había desmontado, empieza de nuevo |
| «Reducir movimiento», «Atenuar luces intermitentes» o imágenes animadas desactivadas en Accesibilidad | No se reproduce: solo la carátula fija |
| Modo de bajo consumo | Igual |
| Aviso de poca memoria | Se suelta lo primero de todo y no vuelve en 5 minutos |
| «Modo de datos reducidos» en la red | No se descarga |

## Animación

**Frenado y arranque por velocidad**, como en la app Tiempo. Al irse a otra app, la velocidad del vídeo baja de 1
a 0 en un segundo; al volver, sube de 0 a 1. Son 20 cambios de `AVPlayer.rate` con las curvas del sistema
(`UnitCurve.easeOut` y `.easeIn`), y nada más: no queda ningún temporizador. Si se vuelve a media frenada, acelera
desde la velocidad que llevara.

Los vídeos de Apple lo admiten: con uno de álbum, uno de artista y uno de playlist, `canPlaySlowForward` es
verdadero y a velocidad 0,75, 0,5, 0,25 y 0,1 avanzan justo eso en un segundo. Si algún día uno no lo admite, se
funde con la carátula fija en vez de frenar.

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

Las tarjetas normales de álbumes y playlists, en Inicio, Novedades y la biblioteca. Apple tiene vídeo para algunas,
pero la respuesta de la página no dice para cuáles: habría que hacer una petición por tarjeta a la vista, y
con ocho vídeos de tope no se moverían todas. Queda para cuando se sepa lo que cuestan las mezclas.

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

Tomadas con otras compilaciones en marcha. **No valen como validación.** El decodificador es un proceso del sistema
(`VTDecoderXPCService`): mirar solo la app engaña.

| App real, sin música | App | Decodificador | Suma |
|---|---|---|---|
| Álbum, apagadas | 36 MB | — | 36 MB |
| Álbum, 486×486 | 39 MB | 11 MB | 50 MB |
| Artista, apagadas | 38 MB | — | 38 MB |
| Artista, 1024×576 | 42 MB | 19 MB | 61 MB |
| Página de una mezcla, 486×486 | 69 MB | 10 MB | 79 MB |
| Inicio con **una** mezcla moviéndose, 456×456 | 79 MB | 10 MB | 89 MB |

- Las dos últimas son las menos favorables y faltaban en la primera versión de este documento. No tienen su pareja
  «apagadas», así que no se sabe cuánto es del vídeo y cuánto de la página.
- La de Inicio es de antes de moverlas todas. **Con todas será mayor.** En la interfaz de prueba, con cuatro vídeos,
  el decodificador ocupaba 30 MB, frente a unos 10 con uno.

Lo que cuesta **cada vídeo**, según cómo se mire:

| | 486×486 | 1024×576 |
|---|---|---|
| App real, encendidas menos apagadas | 14 MB | 23 MB |
| Programa de prueba con un solo reproductor | 18 MB | 30 MB |

De ahí el «entre 14 y 30 MB» de los comentarios del código. Con una canción sonando la app ocupaba unos 111 MB:
quedan unos 39 para llegar a 150.

## Pendiente de medir

Con el Mac tranquilo, sin compilaciones ni otras copias de Presto:

1. [ ] **Inicio con música sonando y todas las mezclas animadas, contra 150 MB.** Es la que decide si se quedan así.
       Desde la carpeta del proyecto, y con `Scripts/build.sh Release` ya hecho:
       ```
       open -n -W build/Build/Products/Release/Presto.app --env PRESTO_ROUTE=home --env PRESTO_MOTION_WAIT=60 --env PRESTO_MOTION_CHECK=/tmp/inicio.json
       ```
       Hay un minuto para poner una canción **y volver a Inicio, arriba del todo**. Después mide medio minuto y se cierra sola.
       La cifra es `totalMB` (app, audio y decodificador); `videos` dice cuántas se movían y `audioMB` no puede ser 0.
2. [ ] Lo mismo añadiendo `--env PRESTO_ANIMATED_ARTWORK=0`, para saber cuánto es de los vídeos.
3. [ ] Las dos anteriores con `PRESTO_ROUTE=album:123` y `PRESTO_ROUTE=artist:123`.
4. [ ] Lo que queda ocupado tras soltar los vídeos, después de muchas páginas seguidas.
5. [ ] Procesador en reposo y desplazamiento en Inicio, antes y después: `PRESTO_SELFTEST=1 swift run -c release UIPreview`.
6. [ ] `NSImage` y Nuke frente a `AsyncImage`.

## Sin comprobar

- El frenado, el fundido y varias mezclas a la vez **en la app real**: están probados en la interfaz de prueba, y los
  vídeos de Apple aguantan esas velocidades en un programa aparte. Nadie los ha visto en movimiento.
- El cambio de verdad a otra app: en las pruebas se simula. Con otra ventana de Presto delante, la principal
  también deja de estar activa y debería frenar igual.
- «Reducir movimiento», bajo consumo, «Aumentar contraste» y los demás ajustes activados de verdad en el sistema.
- «Atenuar luces intermitentes»: hay prueba de que, activado, no hay vídeo, pero no de que se lea bien del sistema. SwiftUI
  no deja cambiarlo y en este Mac está apagado.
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
  ventana que nunca se enseña. 8 de las pruebas del paquete se saltan siempre: son las que preguntan a Apple de verdad.

## Cómo deshacerlo

- Sin tocar código: `PRESTO_ANIMATED_ARTWORK=0`.
- Un solo sitio: quitar la línea `.animatedArtwork(…)` de `DetailPage.swift`, `ArtistPage.swift` o `CardViews.swift`.
- Todo: `git revert` de los commits de `trabajo/fase-8-caratulas`.

## Cambios tras la verificación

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
