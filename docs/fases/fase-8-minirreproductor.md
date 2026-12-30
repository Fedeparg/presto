# Fase 8 — Minirreproductor

Rama `trabajo/fase-8-minirreproductor`, sobre `4f8baac`. Equipo: macOS 27.3, Xcode 27; la app pide macOS 26. Todo se ha probado con `UIPreview` (datos inventados) y en segundo plano. **No se ha abierto la app real ni se ha reproducido música.**

Origen de cada afirmación: **[Apple]**, leído en la página enlazada; **[Música]**, leído en los menús y textos de `Music.app`; **[prueba]**, comprobado con la autoprueba o con un experimento en `UIPreview`; **[SDK]**, leído en la interfaz de SwiftUI instalada; **[supuesto]**, no comprobado.

---

## 1. Qué hace el de Música

De la guía [Usar el minirreproductor de Música en el Mac](https://support.apple.com/es-es/guide/music/mus71d7dcfce/mac) y de la de [atajos](https://support.apple.com/guide/music/keyboard-shortcuts-mus1019/mac), consultadas el 30-12-2026:

| Qué | Qué dice Apple |
| --- | --- |
| Controles al pasar el ratón | «Cuando muevas el puntero sobre la ilustración, aparecerán los controles» |
| Tamaño grande | La ilustración, un regulador para moverse por la canción y botones de volumen, letra y cola. Arriba a la izquierda, los de la ventana |
| Tamaño pequeño | Botón Más ▸ «Ocultar ilustración grande» y «Mostrar ilustración grande» |
| Letra y cola | Un botón cada una |
| Botón verde | Abre el reproductor a pantalla completa |
| Abrirlo | Ventana ▸ Cambiar a minirreproductor, o un clic en la ilustración de los controles de reproducción |
| Por encima de las demás | Ajustes ▸ Avanzado ▸ «Mantén el minirreproductor delante del resto de las ventanas» |
| Sin canción | No se puede abrir: hace falta que suene algo |
| Atajos | «Open or close MiniPlayer»: ⌥⌘M o ⇧⌘M |

En el menú Ventana hay **dos** órdenes distintas [Música]: «Minirreproductor», que lo abre o lo cierra, y «Cambiar a minirreproductor» (⇧⌘M), que pasa a llamarse «Cambiar desde minirreproductor». La guía junta los dos atajos en una línea; que ⌥⌘M sea el de la primera es una deducción, porque el de la segunda está escrito en los textos de la app.

## 2. Qué hace el de Presto

| Qué | Música | Presto |
| --- | --- | --- |
| Ilustración grande con los controles encima | Sí | Sí, en cristal |
| Tamaño pequeño | Sí | Sí: miniatura, título, transporte, progreso y Más, siempre a la vista |
| Anterior, reproducir o pausar, siguiente, posición | Sí | Sí |
| Volumen | Botón | Botón que abre el deslizador a su lado, como la barra. En el pequeño, dentro de Más |
| Letra y cola debajo | Sí | Sí, una a la vez, en los dos tamaños. En el pequeño se abren desde Más |
| Aleatorio y repetir | [supuesto] | En Más |
| Botones de la ventana solo con el ratón encima | [supuesto] | Sí |
| ⌥⌘M, ⇧⌘M | Sí | Iguales |
| Delante de las demás ventanas | En Ajustes | En Ventana y en Más: Presto no tiene Ajustes |
| Abrirlo sin canción | No | Sí, con «No se está reproduciendo nada» y el transporte desactivado |
| Botón verde: pantalla completa | Sí | No (apartado 7) |
| Abrirlo desde la ilustración de la barra | Sí | No (apartado 7) |
| Buscar canciones | Sí | No (apartado 7) |
| Órdenes de la canción (añadir, favorito) en Más | [supuesto] | No (apartado 7) |

Con él delante, los menús Controles y Visualización actúan sobre él: ⌃⌘U abre su letra y ⌥⌘U su cola.

## 3. Cómo está hecho

Archivos nuevos en `PrestoUI/MiniPlayer/`:

| Archivo | Qué hay |
| --- | --- |
| `MiniPlayerScene.swift` | La ventana: `Window` con `hiddenTitleBar`, `windowResizability(.contentSize)`, `defaultPosition(.topTrailing)`, `defaultLaunchBehavior(.suppressed)`, `restorationBehavior(.disabled)` |
| `MiniPlayerModel.swift` | Qué panel está abierto, y si la ventana lo está |
| `MiniPlayerLayout.swift` | La lógica sin vistas: qué controles hay en cada tamaño, cuándo se ven, medidas |
| `MiniPlayerView.swift`, `MiniPlayerControls.swift` | Las vistas |
| `MiniPlayerCommands.swift` | Las órdenes del menú Ventana |
| `WindowLevelSetter.swift` | La excepción de AppKit (apartado 4) |
| `MiniPlayerAutomation.swift` | Lo que usan las pruebas |

**El estado es el mismo.** Recibe el `PlayerBarModel` de la ventana principal. No hay suscripciones ni peticiones propias. La carátula sale del mismo canal de imágenes, al tamaño de la ventana.

**Una sola letra para dos ventanas.** La ventana principal la suelta al cerrar su panel o al cerrarse. Si el minirreproductor la sigue enseñando, la vuelve a pedir (sale de la caché, con un instante de «cargando»). Al revés, cerrarla aquí no se la quita a la principal.

**Por qué `Window` y no `UtilityWindow`.** Una ventana auxiliar flota siempre y se esconde al cambiar de app; aquí las dos cosas son lo contrario de lo que se quiere.

**Tamaño.** Lo decide el contenido: 300 × 300 grande y 300 × 96 pequeño. Con un panel abierto se puede estirar a lo alto. Crece hacia abajo (`windowResizeAnchor(.top)`).

### Lo que ha salido probando

Todo [prueba], en macOS 27.3:

- **SwiftUI no lista las ventanas en el menú Ventana si solo hay una con órdenes.** En `UIPreview`, con la principal y las auxiliares sin órdenes, «Presto ⌘0» no salía a pesar del `keyboardShortcut("0")`; al dejarle las suyas a otra ventana, sí. La app declaraba las escenas igual, así que lo más probable es que ⌘0 no funcionara allí (no comprobado). Ahora la orden la pone `MiniPlayerCommands`.
- **Un clic en el Dock no trae la ventana principal si el minirreproductor está abierto**: para el sistema ya hay una ventana. Lo resuelve `applicationShouldHandleReopen`.
- **SwiftUI retiene cosas de una ventana cerrada**: el último valor de un `@State`, el cierre de `onHover` y los de `Slider`. Por eso el modelo no está en un `@State`, y ni el lector del ratón ni el progreso lo reciben. Quien cambie esas vistas debe pasar la autoprueba, que lo vigila.
- **`ignoresSafeArea` con `contentSize` deja 32 puntos de más por abajo.** `UnderTitleBar` los descuenta.

## 4. Excepción de AppKit

Una: `WindowLevelSetter` (una vista vacía que pone `NSWindow.level`).

SwiftUI tiene `windowLevel(_:)` desde macOS 15 [SDK], pero **solo se aplica al abrir la ventana** [prueba]: al cambiar la preferencia, la escena se vuelve a evaluar y el nivel sigue en 0; volver a llamar a `openWindow` tampoco lo cambia; al cerrar y abrir, sí. Sin la excepción habría que cerrar y abrir la ventana al marcar la opción.

Lo demás es SwiftUI. Mover la ventana desde la ilustración usa `WindowDragGesture`; esconder los botones de la ventana, `toolbarVisibility(_:for: .windowToolbar)`. También se reutilizan `WindowVisibilityReader` y `TextSizeKey`, que ya estaban.

## 5. Accesibilidad

- **Sin ratón.** Los controles aparecen también con el foco del teclado, VoiceOver o Control por botón. Escondidos, la ilustración ofrece las mismas órdenes como acciones.
- **VoiceOver.** Botones con etiqueta; letra y cola dicen si están abiertas; el volumen dice su valor; la posición es un `Slider` con el tiempo como valor. El título incluye el álbum, que no se ve.
- **Texto.** Estilos del sistema con `.prestoFont`. Del 100 al 200 % cabe todo [prueba]. A partir del 150 %, en el pequeño los controles pasan a su propia fila.
- **Sin depender del color.** Un botón encendido lleva fondo además del color.
- **Movimiento.** Los controles se funden y el icono de reproducir cambia con el efecto del sistema. Con «Reducir movimiento», el volumen se abre sin animación.
- **Transparencia y contraste.** El cristal y los controles son del sistema y deberían adaptarse solos [supuesto]: no se han mirado con esos ajustes puestos.

La cola sigue al 100 % dentro del minirreproductor: es `QueuePanel`, de otro agente. Crecerá cuando crezca ella.

## 6. Pruebas y cifras

```bash
PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=mini swift run UIPreview
PRESTO_SNAPSHOT=/tmp/mini.png PRESTO_MINI=1 PRESTO_MINI_HOVER=1 swift run UIPreview
```

Las variables de las capturas están en `UIPreview/MiniPlayerSnapshot.swift`. En Release, los repintados solo se cuentan con `PRESTO_BODY_COUNT=1`.

**Cifras** (autoprueba en Release, solo con la parte `mini`):

| Qué | Cuánto |
| --- | --- |
| Memoria al abrirlo | 55 → 56 MB |
| Sonando | 4 ms de procesador por segundo; solo se repinta el progreso, una vez por segundo |
| Sonando y tapado | 0,2–0,5 ms por segundo, sin repintados |
| En pausa | 0,1 ms por segundo, sin repintados |
| Cerrado | El modelo no existe y nada suyo se repinta |

Al cerrarlo al final de la prueba, tras tres tamaños de texto y tres reaperturas de la principal, la app queda en 90 MB. En el autotest entero, donde llega con todo lo anterior ya recorrido, en 112–121 MB (111 antes de abrirlo). No se ha separado cuánto es del minirreproductor.

**Pruebas unitarias:** 18 nuevas, en `MiniPlayerTests`. `swift test` entero: 819 pruebas, una falló (`aFullReadDoesNotRepaintOncePerPage`, de la biblioteca: espera un tiempo máximo y la máquina estaba muy cargada). Repetido su grupo tres veces, pasó las tres.

**Autotest:** la parte `mini`, 64 comprobaciones, cuatro vueltas seguidas sin fallos. El entero, con ella incluida, 192 comprobaciones sin fallos en la vuelta final. Esa vuelta se hizo con el ejecutable copiado bajo otro nombre, para que tuviera preferencias propias. Las cinco anteriores, con el nombre normal, tuvieron entre 4 y 8 fallos cada una; lo que se sabe de ellos está debajo.

Los fallos vistos por el camino, para quien los encuentre después:

- **Los `UIPreview` de varias copias se estorban.** Comparten las preferencias (el tamaño de texto de una llega a la otra) y la esquina donde se aparcan, así que una puede tapar a otra. Tapada, la ventana no se pinta y fallan partes distintas en cada vuelta. En todas las vueltas de esta fase había otros en marcha.
- **«Doble clic en una canción del catálogo»** falla a veces también en la rama de partida, y cuando falla suelen caer detrás los de la letra.
- **«Sin repintar la página»**, al abrir la letra a pantalla completa, falla con `PRESTO_BODY_COUNT=1`, también en la rama de partida.
- **El tamaño guardado de la ventana de pruebas** no se olvidaba al pasar de `WindowGroup` a `Window`. Era de esta rama y está arreglado.
- **La ilustración se repintaba entera al tapar o destapar la ventana.** Era de esta rama y está arreglado: ahora solo se repinta el progreso. La prueba detecta si otra app la tapa a media medida, lo dice y la repite.
- Los demás fallos de las vueltas enteras (rueda y seguimiento de la letra, botones de la cola, barra a 900 puntos, reproducir desde un álbum) cambiaron de una a otra. Encajan con la ventana tapada, pero no se han seguido uno a uno.

## 7. Pendiente

| Qué | Por qué |
| --- | --- |
| Abrirlo desde la ilustración de la barra | `PlayerBarView` la está cambiando otro agente. Basta con `openWindow(id: MiniPlayerScene.id)` |
| Botón verde a pantalla completa | La pantalla completa de Presto vive dentro de la ventana principal. El botón está desactivado |
| Buscar canciones | El buscador vive en la ventana principal |
| Menú de la canción en Más (añadir, favorito) | Esas órdenes necesitan la página de la que viene la canción |
| Estirarlo con la ilustración grande | SwiftUI no puede fijar la proporción de una ventana [SDK] y se deformaría. Haría falta otra excepción de AppKit |
| Pasar «delante del resto» a Ajustes | Cuando haya ventana de Ajustes |
| Recordar si estaba abierto al salir | No se sabe qué hace Música; ahora empieza cerrado |
| Carátulas animadas | Son de otro agente |

## 8. Sin comprobar

Exige la app delante, VoiceOver o cambiar ajustes del sistema:

- Arrastrar la ventana desde la ilustración o desde el fondo del tamaño pequeño.
- Que se quede encima de **otras apps**, y qué pasa con una a pantalla completa. Solo se ha leído el nivel de la ventana.
- Que los controles aparezcan y se vayan con un ratón de verdad, también al pasar por los botones de la ventana.
- Los atajos pulsados: ⌥⌘M, ⇧⌘M, ⌘0, y Espacio, ⌘→, ⌃⌘U y ⌥⌘U con el minirreproductor delante. Las órdenes de Ventana se han elegido desde el menú; las que dependen de la ventana activa, no.
- **Espacio con el foco en un botón.** Es el atajo de reproducir o pausar y los menús van antes, así que probablemente pause en vez de pulsar el botón. Pasa igual en la ventana principal.
- El menú Más: su contenido no se ha abierto.
- Que la posición de la ventana se recuerde al cerrarla y abrirla.
- Las animaciones en movimiento, y el aspecto con «Reducir transparencia», «Aumentar contraste» y «Texto en negrita».
- Con las dos ventanas abiertas, VoiceOver puede anunciar dos veces el cambio de tamaño del texto.
- La app real, con su motor y su cuenta. En macOS 26, nada.

## 9. Al fusionar

Archivos compartidos tocados:

| Archivo | Cambio |
| --- | --- |
| `AppCore/PrestoScene.swift` | La escena, el identificador de la ventana principal (sigue siendo `main`) y `applicationShouldHandleReopen` |
| `PrestoUI/RootView.swift`, solo `PrestoCommands` | Los menús miran también al minirreproductor; se añade `MiniPlayerCommands()` |
| `Support/L10n.swift` y los dos `Localizable.strings` | Siete textos, al final |
| `UIPreview/UIPreviewApp.swift` | `Window` en lugar de `WindowGroup`, como la app; la escena; no cerrar la app durante la prueba |
| `UIPreview/SelfTest.swift` | La parte `mini`, `inWindow` y `cpuSeconds` |

Reutiliza `QueuePanel(player:isVisible:)`, `LyricsContent(player:root:style:)`, `ArtworkView`, `VolumeControl.symbol(for:)` y `QueuePanel.width`: si cambian de forma, hay que ajustar `MiniPlayerView`. Si la cola deja de tener ancho fijo, la máscara de su línea izquierda sobra. Si otra ventana única pasa a tener órdenes propias, saldrán dos «Presto ⌘0»: la autoprueba lo detecta («ningún atajo repetido») y se quita `MainWindowButton`.

**Deshacerlo:** quitar `MiniPlayerScene` de las dos escenas y `MiniPlayerCommands()` del menú; el resto queda sin usar.
