# Fase 9 — La cápsula, la cola, el minirreproductor y el vídeo

Rama `trabajo/fase-9-reproductor`, desde `556b929`. Equipo: macOS 27.3; la app pide macOS 26. Todo está probado con `UIPreview` (datos de mentira) y en segundo plano. **No se ha abierto la app real, ni ha sonado nada.**

## Resumen

- **La cápsula se centra en la página** y ya no tapa la cola ni la letra.
- **La cola se parece a la de Música** y admite canciones, selecciones y álbumes arrastrados, en el sitio donde se sueltan.
- **El minirreproductor es de una pieza con la carátula.**
- **Todo se hace también con el teclado:** reordenar la cola con ⌥↑ y ⌥↓, y sacar los controles del minirreproductor con el tabulador.
- **No hay botón de AirPlay ni imagen en imagen.** macOS no los permite aquí con API pública; los motivos, [más abajo](#airplay-por-qué-no-hay-botón).

## La cápsula

| Antes | Ahora |
| --- | --- |
| Centrada en la ventana: con un panel abierto le pasaba por encima | Centrada entre la barra lateral y el panel. Se aparta con la misma curva con la que se abre el panel |
| A 760 puntos con la cola abierta, la página se quedaba en unos 250 | Si a la página le quedan menos de 480, la barra lateral se pliega. Vuelve al cerrar el panel o al ensanchar la ventana |
| Línea de progreso de unos 4 puntos | De 2, como en Música. El deslizador del sistema sale en su sitio con el ratón, el teclado o al arrastrar, y es siempre quien recibe los clics |
| Sin nada cargado, un cuadrado gris y un «…» que no responde | «No se está reproduciendo nada» |
| El altavoz decía «Volumen, activado» a VoiceOver | Dice el tanto por ciento. Al abrir el deslizador el foco pasa a él, y al cerrarlo vuelve al botón |

- **Si se enseña la barra lateral a mano con un panel abierto, se queda:** manda lo último que se ha pedido (`PanelRoom`).
- **Una columna después de la otra.** Si la barra vuelve antes de que el panel se haya ido, el sistema ensancha la ventana.
- **Se puede ocultar nada más volver.** Durante un segundo, cualquier cambio se tomaba por una respuesta atrasada del sistema y se deshacía, también si era una orden del menú. Ahora se deja de esperar en cuanto el sistema contesta.
- **La barra lateral vuelve fuera de la respuesta del sistema** que avisa de que el panel se ha ido (`PanelInspector`). Hecho dentro, la cápsula a veces se repintaba antes del cambio y se quedaba centrada en la ventana, encima de la barra. Lo veía la prueba `staysOverThePage`: fallaba en 11 de 23 pasadas a solas, y ahora en ninguna de 24.
- Esto cambia la decisión de la [fase 8](fase-8-integracion.md#cómo-se-han-resuelto-los-choques), «la barra va sobre toda la ventana y no se mueve».

## La cola

| Antes | Ahora |
| --- | --- |
| 52 puntos vacíos arriba | Debajo de la barra de título, la reproducción automática, en una cápsula ancha (en la barra la tapaba el campo de buscar de la página) |
| Duración en cada fila, y «…» solo con el ratón | El «…», siempre; la duración pasa a la ayuda |
| «Vaciar» como un enlace azul | En rojo |
| El historial solo se distinguía por estar más apagado | VoiceOver añade «Ya ha sonado» |
| La duración se leía como una hora, «3:45» | En palabras |
| Reordenar, solo con el ratón o desde un menú | También con ⌥↑ y ⌥↓ sobre la canción elegida |
| Con «Reducir movimiento», las filas se desplazaban al quitar, mover o vaciar | Cambian sin moverse |

### Arrastrar

| Qué | Cómo |
| --- | --- |
| Qué se arrastra | Canciones de cualquier lista, también las destacadas de un artista, y las tarjetas de álbumes, playlists y canciones |
| Varias canciones | Si la fila es una de las elegidas, van todas y en su orden |
| Dónde entra | Donde está la línea del sistema. Sobre el historial, a continuación: lo ya oído no se cambia |
| Con la lista acabada, que se enseña otra vez desde la primera | También donde está la línea. Debajo de la última, detrás de ella; «Añadir a la cola» no cambia: al reanudar se sigue por lo añadido |
| Con la cola vacía | En cualquier parte |
| Lo que no va en una cola (un artista, un vídeo, una canción no disponible) | No entra |
| En el minirreproductor | Igual, desde la ventana principal |
| A otra app | No se le ofrece nada: ni un archivo ni el título |
| Reordenar | Como hasta ahora, arrastrando la fila |

- **Sin arrastrar** se hace lo mismo con «Reproducir a continuación» y «Añadir a la cola», y luego ⌥↑ y ⌥↓.
- **El motor no tiene «añadir aquí»:** se añade al final y se lleva a su sitio. Al sistema le llega un solo cambio, porque el motor junta los seguidos. Una orden propia en `Engine` sería más limpia; no se ha tocado porque otra rama lo está probando con música real.
- **Si lo soltado tarda en cargar** y entretanto la canción de delante ya ha sonado, entra en primer lugar; si se ha quitado, al final.
- **En una cola corta, lo soltado entra sin animar.** Con pocas pendientes, lo siguiente está arriba gracias a un hueco bajo la última fila. Mientras se anima una fila nueva, el sistema deja la lista sin ese hueco y saltaba al historial. Si el hueco no se ve, se anima.
- **Una lista del sistema sin filas no deja soltar nada,** así que la vacía conserva una, transparente y oculta para VoiceOver.
- **Rareza del sistema:** en los 10 puntos de margen por encima de la primera fila se marca la lista entera y lo soltado va al final. Al reordenar pasa lo mismo.
- **No se arrastran** las sugerencias que salen al escribir en Buscar ni la carátula grande de una página.

## El minirreproductor

| Antes | Ahora |
| --- | --- |
| Una losa de cristal tapaba el tercio de abajo de la carátula | Los controles van sobre la propia carátula, desenfocada y oscurecida, de borde a borde |
| La cola y la letra eran un bloque blanco u opaco debajo | Siguen con los colores de la carátula (`ArtworkBackdrop`) |
| Aleatorio y repetir, dentro de Más | A los lados del transporte |
| Con solo el teclado, los controles no se podían sacar | El tabulador los saca. Que el sistema ponga el foco al abrir la ventana no cuenta |

Los controles son siempre blancos: `.primary` se mezcla con lo que hay detrás del material y, con una carátula clara, el artista no llegaba a 3:1.

## El vídeo

- **La línea de tiempo no salta en otro vídeo.** Si se abría otro con el ratón aún pulsado, al soltar saltaba el nuevo. Usa la misma pieza que las otras barras (`PlaybackScrub`).

## Los cierres inesperados

- **La cola se queda sin filas antes de desmontarse** (`QueueMount`), también en el minirreproductor. Al quitar una lista, AppKit puede volver a pedirle filas a SwiftUI, que ya las ha soltado; así se cerró la app una vez. Ocultar o enseñar la ilustración del minirreproductor con la cola abierta ya no la desmonta: es la misma lista, con su posición y lo elegido. El arreglo sale del informe de aquel cierre: **no se ha podido repetir a voluntad**.
- **`UIPreview` se cierra donde falla una excepción de Objective-C** (`NSApplicationCrashOnExceptions`). Hubo seis cierres cuyo informe apuntaba a un sitio inocente; el próximo dirá la causa. Solo está en la app de pruebas.
- **Las pruebas de la interfaz también se cerraban,** en 6 de 8 pasadas. Al coger el foco el campo de Buscar, el sistema abre su ventana de rellenar contraseñas, que lleva otro proceso, y en las pruebas no hay una app en marcha que la atienda. Se apaga solo dentro del proceso de pruebas (`NSAutoFillHeuristicsEnabled`, en `Mounted`): 0 de 8. Ese nombre no está documentado; si dejara de valer, volverían los cierres de las pruebas. La app no lo lleva, y ahí no se ha visto ninguno.
- **El bucle de diseño de la cola** (`6772f76`) sigue arreglado, con su prueba (`theRoomBelowDoesNotMakeThePanelTaller`).

## Lo que ya estaba

- **Accesibilidad 30** (la posición del vídeo, sin la duración): se arregló antes de esta rama.
- **Calidad 33** (`trailingInset`, un nombre que mentía): la función ya no existe.

## AirPlay: por qué no hay botón

Habría que poner `AVRoutePickerView`, el selector del sistema, y **no dirige lo que reproduce MusicKit en el Mac**.

- Su cabecera en el SDK dice que en macOS solo se dirige lo que sale de un `AVPlayer`: «Media from an AVPlayer […] can be routed to compatible AirPlay destinations». Su propiedad `player` pide uno.
- La música la reproduce `ApplicationMusicPlayer`, que no enseña ningún `AVPlayer`, y en la interfaz de MusicKit para macOS no hay nada sobre rutas.
- En los foros de Apple se ha pedido varias veces ([744128](https://developer.apple.com/forums/thread/744128), FB13521393) y no hay solución publicada.

Un botón así se abriría, dejaría elegir un altavoz y el sonido seguiría en el Mac. **No se ha probado con sonido.** Mientras tanto sirve la salida de sonido del Centro de control. El hueco junto al volumen (`showOutput`) sigue preparado y no se ve.

## Imagen en imagen: por qué no está

El vídeo lo reproduce MusicKit JS dentro de una vista web, y ahí **no se puede encender con API pública**. Comprobado en macOS 27.3 con un vídeo mudo generado para la prueba, sin reproducirlo:

| Camino | Resultado |
| --- | --- |
| `WKWebViewConfiguration.allowsPictureInPictureMediaPlayback` | Solo existe en iOS |
| `webkitSupportsPresentationMode('picture-in-picture')` en la página | `false`, también con la pantalla completa de elementos permitida |
| La preferencia que lo enciende | Es privada (`_allowsPictureInPictureMediaPlayback`) y viene apagada |
| `AVPictureInPictureController` y `AVPlayerView` | Piden un `AVPlayer`, y MusicKit JS no lo da |

Lo más parecido ya existe: «Mantener siempre encima» en la ventana del vídeo.

## Accesibilidad

- **Teclado.** ⌥↑ y ⌥↓ en la cola, el tabulador en el minirreproductor y el foco del volumen. Todo lo que se arrastra tiene su orden en un menú.
- **VoiceOver.** El volumen, el historial y las duraciones, como se cuenta arriba. Quien recibe el foco en la línea de progreso sigue siendo el deslizador del sistema.
- **Movimiento.** Con «Reducir movimiento» no se desplazan las filas de la cola ni se anima el pliegue de la barra lateral.
- **Contraste.** Con «Aumentar contraste», el artista de la cápsula deja de ir apagado.
- **Texto.** El minirreproductor se ha mirado al 100, 150 y 200 %.

## Componentes del sistema

`List` con `onMove` y `dropDestination`, `draggable`, `DragConfiguration`, `Slider`, `onKeyPress`, materiales, `inspector` y `NavigationSplitView`.

**Una excepción de AppKit nueva:** `Navigation/SidebarFoldsInPlace.swift` pone `NSSplitViewItem.collapseBehavior` en la barra lateral. Sin ella, la ventana crece 238 puntos cada vez que la barra vuelve; SwiftUI no deja elegirlo. Además, `NSApp.currentEvent` dice si el foco del minirreproductor ha llegado con el tabulador. Las dos están en la [tabla de excepciones](fase-8-integracion.md#excepciones-de-appkit-en-la-interfaz). `RootModel` no usa AppKit: «Reducir movimiento» se lo dice la ventana.

## Verificación

| Qué | Resultado |
| --- | --- |
| `swift test`, entero | 1907 pruebas, todas bien |
| Autotest `panel` | 22 de 22 |
| Autotest `player` | 113 de 113 |
| Autotest `queue-drag` | 13 de 13 |
| Autotest `mini` | 79 de 79 |
| Autotest `video` | 27 de 27 |
| Autotest `keys` y `menu` | 21 de 21 y 27 de 27 |
| Autotest `reposo` | 39 de 39 |
| Autotest `text` y `lyrics` | 36 de 36 y 63 de 63 |

Todo pasado con los arreglos de la verificación independiente dentro. **`lyrics` falló una vez antes de ellos:** en una de las tres pasadas de quien verificó no se abrió la pantalla completa con el botón del panel, y con eso cayeron 6 de 63. No se ha averiguado por qué; después ha ido bien.

Capturas en claro y oscuro, a 1326, 900 y 760 puntos y del minirreproductor, comparadas con las de antes. Son anteriores a los últimos arreglos, que no cambian el aspecto.

**Abrir y cerrar la cola once veces, una cada 60 ms,** a veces la dejaba anotada como abierta con la columna cerrada. Es anterior a esta rama. Lo arregló la de limpieza de pruebas (`abe57b4`) y aquí se ha traído ese mismo commit (`a7e882d`), porque los dos cambios tocan `PanelInspector` y hacía falta verlos juntos: antes fallaban 2 de 3 pasadas de `panel`; después, ninguna de 5.

### Sin comprobar

- **Un arrastre de verdad con el ratón.** El autotest coge el arrastre justo antes de que llegue al sistema y lo suelta él; lo que no se ha visto es el sistema llevándolo, ni la imagen que acompaña al cursor.
- **La cola con la cuenta y con sonido:** soltar un álbum a medio cargar está probado con un motor de mentira.
- **VoiceOver de oído,** y «Reducir transparencia» y «Aumentar contraste» puestos en el sistema.
- **La parte `front` del autotest,** que necesita la app delante.

## Al juntar esta rama

Con `trabajo/fase-9-integracion` en `1654d55` chocan 15 archivos. Está mirado con `git merge-tree`, **sin juntarlas ni compilar el resultado**. Si esa rama ha avanzado, hay que volver a mirarlo:

`git merge-tree --write-tree --name-only trabajo/fase-9-reproductor trabajo/fase-9-integracion`

| Archivo | Qué hacer |
| --- | --- |
| `Navigation/DragBoard.swift`, `Navigation/DragViews.swift` | **Los de allí:** los de aquí son una parte, con los mismos nombres |
| `Navigation/PanelInspector.swift` | **El de aquí:** es el de allí más el aviso de que el panel se ha ido |
| `Player/QueueDisplay.swift` | Es `PlaybackQueue.swift` con otro nombre. Quedarse con el nombre de allí, `QueueDisplay`, y añadir delante `QueuePlace`, de aquí |
| `Queue/QueuePanel.swift` | Lo de aquí, más `QueueSpeech.removed()` al quitar una y `QueueSpeech.cleared()` al vaciar. Falta añadir `QueueSpeech.moved` en ⌥↑ y ⌥↓, que allí no existen |
| `Queue/QueueRow.swift` | Las animaciones de aquí y los avisos de `QueueSpeech` de allí. La etiqueta de la fila, sin la duración, y el valor de aquí (`QueueEntrySpeech`): duración en palabras y «Ya ha sonado» |
| `Player/PlayerSpeech.swift` | Lo de aquí |
| `DisplayModels.swift`, `Support/L10n.swift`, los dos `Localizable.strings` y `docs/fases/README.md` | Los bloques de las dos |
| `UIPreview/SelfTest.swift` | Lo de allí, que reparte las partes con `Part`. Añadir `queue-drag` (`QueueDragSelfTest.run()`), también en la pasada entera, y `PlayerSelfTest.narrowPanels()` en `panel` |
| `UIPreview/PlayerSelfTest.swift` | Las dos cosas: ⌥↑ y ⌥↓, de aquí, y la espera a que el panel acabe de abrirse, de allí. La canción elegida, con el `guard` de allí |
| `PlayerTests.swift` | `QueueDisplay` de allí con `at: .next` de aquí. La etiqueta de la fila no lleva la duración |

**Lo que no choca pero no compila hasta cambiarlo** (al menos esto): en `QueueDragSelfTest`, `CapsuleTests`, `QueueDropTests` y `QueueTests`, la cola de la interfaz sigue llamándose `PlaybackQueue`; allí es `QueueDisplay`.

Una vez juntas, los fijados y las playlists de la barra lateral se pueden soltar en la cola sin más cambios.

## Para decidir

- **Si la app publicada también debe cerrarse** al primer fallo de Objective-C (`NSApplicationCrashOnExceptions`). A favor, el informe dice la causa; en contra, algún fallo que hoy pasa sin notarse la cerraría.
- **Si la barra lateral debe plegarse sola** en ventanas de menos de unos 990 puntos al abrir la cola o la letra. La alternativa es una página de 250 puntos, donde no cabe la cápsula.

## Cómo deshacerlo

Cada punto es un commit, salvo la cápsula en la página, que se arregló después en `6616dcb` y `41ab848`, y arrastrar, en `3049fa1` y `3bec33d`. Dos parejas dependen una de otra y se quitan en este orden: arrastrar (con sus arreglos, y luego `f6475e7`) antes que añadir en medio de la cola (`b71470c`), y el minirreproductor (`ef7bc60`) antes que la línea fina de la cápsula (`c69e360`).
