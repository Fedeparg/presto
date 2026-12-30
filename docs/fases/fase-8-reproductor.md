# Fase 8 · Reproductor y cola

Rama `trabajo/fase-8-reproductor`, 30-12-2026. Carpetas `PrestoUI/Player/` y `PrestoUI/Queue/`.

## Qué cambia

| Pieza | Antes | Ahora |
|---|---|---|
| Cápsula | Aparecía con la primera canción | Siempre a la vista. Vacía: transporte, letra y cola desactivados, hueco de la carátula y sin progreso. Son las mismas vistas con valores vacíos, así que la primera canción no mueve nada |
| Icono de «sonando» | Cuatro barras | Tres barras con animación fija, como Música en macOS. Frenan y arrancan poco a poco (ver «Barras de «sonando»») |
| Progreso | Línea dibujada y gesto propio | `Slider` del sistema, con tirador solo al pasar el ratón, arrastrar o tener el foco. Salta una vez, al soltar |
| Cola | Lista, arrastre, selección y autoscroll propios | `List` con `onMove`, `onDelete`, `contextMenu(forSelectionType:)`, y un `Menu` «…» en vez del botón ✕, con el ratón encima o con la fila elegida. La duración sigue a la derecha (la primera versión de esta rama la había perdido) |
| Volumen | Desaparecía si no se podía controlar | Siempre en su sitio y activo desde que se abre la app, suene algo o no. Solo se desactiva si el motor dice que no se puede controlar |
| «…» de la cápsula | Desactivado | Menú de la canción que suena: ir al álbum, ir al artista y, con la edición encendida, las órdenes de biblioteca de una fila. En directo, desactivado |
| AirPlay | Desactivado | Oculto (ver «AirPlay») |

Con la música acabada, un panel abierto se queda abierto, dice que no hay nada y se puede cerrar.
Al avanzar la canción, la cola mantiene a la vista lo que se estaba mirando.

## Componentes del sistema

En uso: `glassEffect`, `Slider`, `List`, `Menu`, `Button`, `ScrollViewReader`, `symbolEffect`,
`contentTransition`, `TimelineView`.

No se usan:

- `GlassEffectContainer` y `glassEffectID`: la cápsula es una sola superficie de cristal; no hay otra con la que fundirse.
- `popover` para el volumen: el deslizador se abre dentro de la cápsula.
- `.inspector` para los paneles: vive en `RootView`. Lo hace la rama `trabajo/fase-8-auditoria` (ver «Al fusionar»).

## AppKit que queda en mi pieza

| Archivo | Qué | Por qué | Cifra |
|---|---|---|---|
| `Player/EqualizerIcon.swift` | `NSView` con tres `CALayer` | Ningún símbolo del sistema tiene tres barras que suban y bajen, y las animaciones continuas de SwiftUI trabajan por fotograma | 0,1–0,3 ms de procesador por segundo, frente a 28–185; ojo con lo que no cuenta (ver «Barras de «sonando»») |
| `Player/PlayerCommands.swift` | `PlayerKeyGuard`, monitor de `NSEvent` | Espacio y ⌘ con flechas deben llegar al campo de texto y no al reproductor, y SwiftUI no dice si se está escribiendo en alguno | No es por rendimiento |

`PlayerKeyGuard` se podría quitar si cada `TextField` publicara un `FocusedValue`; están en
`Search/SearchPage.swift` y `Components/LibraryMenu.swift`.

## Qué anima cada cosa

Las animaciones son `.smooth` y `.snappy` del sistema, reunidas en `Player/PlayerMotion.swift`. La
acción sale antes que la animación, y todas se pueden interrumpir.

| Cosa | Animación | Con «Reducir movimiento» |
|---|---|---|
| Reproducir y pausar, repetir, altavoz | `contentTransition(.symbolEffect(.replace))` | Fundido |
| Anterior y siguiente | `symbolEffect(.bounce)` al pulsar | Nada |
| Color de un botón encendido o desactivado | `.snappy` | Igual: solo cambia el color |
| Título y artista, también con la primera canción | `.blurReplace` | Fundido |
| Carátula de la cápsula | Fundido | Fundido |
| Artista por tiempos al pasar el ratón | Fundido | Fundido |
| Cifras del tiempo, solo en la cápsula y a la vista | `.numericText()` | Sin animar |
| Deslizador de volumen | Sale del altavoz | Sin animar |
| Cola | Fundido | Fundido |
| Cápsula que se aparta de un panel | `.smooth` | Cambia de sitio sin animar |
| Quitar, mover o vaciar en la cola | Las de `List` | Las de `List` |
| Cola que avanza con la canción | Scroll `.smooth` | Salta sin animar |
| Barras de «sonando» | Core Animation, 10–30 Hz; un segundo de frenado o de arranque a 30–60 Hz | Quietas, sin frenado |

La letra no tiene transición en esta rama.

## Barras de «sonando»

- **Frenan** durante un segundo al pausar y al pasar Presto a segundo plano: cada barra va desde la altura y la velocidad que lleve hasta su reposo, sin volver atrás. Al volver **arrancan** desde donde estén, ganando velocidad durante otro segundo. Si se interrumpe a medias, sigue desde ahí.
- **Se paran del todo, sin frenado,** con la ventana oculta o minimizada, con la letra a pantalla completa y con «Reducir movimiento».
- La curva está en `EqualizerMotion.swift`, sin nada de pantalla, y se le da a Core Animation ya calculada. No hay temporizadores.
- Comprobado con el autotest: unas 97 lecturas de la altura real en cada cambio, monótonas al frenar y sin saltos, y ráfagas de capturas miradas una a una.

**La decisión de dejarlo en Core Animation es del usuario.** La comparación tiene dos límites: la
cifra de Core Animation no cuenta el trabajo que pasa al compositor del sistema, y va limitada a
10–30 Hz frente a un `PhaseAnimator` sin límite.

**¿Hay un símbolo del sistema que lo haga?** No. Vistos en macOS 27.3 en capturas seguidas,
`waveform`, `waveform.low`, `waveform.mid` y `chart.bar.fill` con cada efecto:

| Efecto | Qué hace |
|---|---|
| `variableColor` | Ilumina las barras por turnos; no cambian de altura |
| `bounce.byLayer`, `wiggle.byLayer` | Mueven el dibujo un poco, entero |
| `breathe` | Agranda y aclara el símbolo entero |
| `drawOn` | Lo borra y lo vuelve a dibujar |
| `.replace` entre `waveform.low`, `.mid` y `waveform` | Lo más parecido, pero desmonta el símbolo en cada cambio |

Además, los `waveform` tienen más de tres barras. El único de tres es `chart.bar.fill`, una escalera fija.

## AirPlay

El botón está oculto: no hay forma pública de que haga algo con el motor actual.

- `AVRoutePickerView` (AVKit, AppKit; no hay equivalente en SwiftUI) elige la salida del `AVPlayer` que se le dé en `player`. `ApplicationMusicPlayer` no expone ninguno, y en las interfaces de MusicKit del SDK no hay nada de salidas.
- En los foros de Apple consta que en macOS ese selector no cambia la salida de `ApplicationMusicPlayer` ([hilo 744128](https://developer.apple.com/forums/thread/744128), FB13521393 y FB13934910). Leído en el resumen del buscador; el hilo no se dejó abrir.
- Visto en una app de prueba en macOS 27.3: el selector se abre y lista los dispositivos aunque no tenga ningún `AVPlayer`. No se ha elegido ninguno, así que sigue sin saberse si cambia la salida de nuestro motor: exigiría enviar audio a un dispositivo.

Mientras tanto, la salida se elige en el Centro de control de macOS. El botón vuelve a salir en
cuanto alguien dé `PlayerBarActions.showOutput`.

## Accesibilidad

Cubierto en el código:

- **VoiceOver.** La canción es un elemento: título, artista y álbum, con valor «Sonando», «En pausa» o «Cargando»; vacía dice «No suena nada». Aleatorio, repetir, letra, cola y volumen son conmutadores con valor; repetir distingue «Todas las canciones» y «Una canción». El progreso dice «1:23 de 3:45» y avanza por segundos: 5 en una canción normal; 10, 15, 30 o 60 si es más larga, para recorrerla entera en 60 pasos como mucho. No se copia al sistema porque `AVPlayerView` avanza un 5 % fijo, que en una hora son tres minutos. El volumen dice el porcentaje. El «…» es un menú con nombre. Cada entrada de la cola es un elemento que se activa para reproducir y lleva su menú como acciones.
- **Teclado.** Todo son controles del sistema. «Mover arriba» y «Mover abajo» sustituyen al arrastre. Suprimir quita, Intro reproduce y Escape cierra lo último abierto desde cualquier sitio de la ventana (ver «Escape»).
- **Texto.** Estilos del sistema. Los iconos, la cápsula y las filas llevan `@ScaledMetric`, pero **en macOS no crecen**: no hay Dynamic Type. El control de tamaño de texto lo hace otra rama y se aplicará aquí tras la fusión. Los títulos largos se cortan en una línea, como antes.
- **Vista.** Con «Reducir transparencia» la cápsula es opaca y con borde (código propio: Apple solo promete adaptar los componentes estándar). Con «Diferenciar sin color», lo encendido lleva fondo. Con «Aumentar contraste», los iconos secundarios pasan a primarios.

Hay pruebas de los textos que se leen, de mover entradas y de la altura de fila, y el autotest lee el
árbol de accesibilidad de la cápsula (roles, nombres y paso del progreso). **No se han visto
ni oído**: VoiceOver, «Acceso total por teclado» y su foco visible, ni el aspecto con texto grande,
negrita, «Reducir transparencia», «Aumentar contraste», «Diferenciar sin color» o «Reducir
movimiento». Requieren cambiar ajustes del sistema.

## Escape

Decisión del usuario: cierra los paneles esté donde esté el foco. Es la acción de cancelar del
sistema (`keyboardShortcut(.cancelAction)`) en un botón invisible a la altura de la ventana,
`Navigation/EscapeKey.swift`; sin monitor de `NSEvent`. Qué cierra sale del estado de `RootModel`
(`escapeTarget`), no de cómo se presente cada panel, así que vale igual con `.inspector`. Por orden:

1. Un aviso abierto, o la letra a pantalla completa: lo de siempre, sin tocar el panel.
2. En Buscar, con el cursor en el campo: borra lo escrito y, vacío, sale del campo. Con el cursor fuera, quita la selección o lo escrito.
3. El volumen o el panel, lo que se abriera último. La cola y la letra nunca están abiertas a la vez.
4. Sin nada abierto no hace nada, y la ventana se queda la tecla para que el sistema no pite. Con la ventana en la pantalla completa de macOS, en cambio, la suelta: ahí Escape es la tecla de salir.

No se usa `onExitCommand` porque solo recibe la tecla si el foco está dentro de la vista.

## Medidas hechas

Todas con la máquina cargada: **a repetir con la máquina tranquila**. Milisegundos de procesador por
segundo, salvo que se diga otra cosa.

| Qué | Cifra | Carga |
|---|---|---|
| Icono aislado: Core Animation | 0,1–0,3 | 7–43 |
| Icono aislado: `symbolEffect` continuo | 55–185 | 7–43 |
| Icono aislado: `PhaseAnimator` | 28–60 | 7–43 |
| Icono aislado: barras repintadas a 3 Hz / 4 Hz | 1,2–3,1 / unos 28 | 7–43 |
| Icono en UIPreview: Core Animation / `PhaseAnimator` / 3 Hz | 1,7 / 143 / 37 | 8–30 |
| Sonando a la vista: línea propia / `Slider` | 1,7–2,4 / 4,7–5,7 | alta |
| Cola de 2.000, primera apertura: propia / `List` | 10,8–35,7 ms / 17–21 ms | alta |
| Cola de 2.000, siguientes: propia / `List` | 1,5–6,7 ms / 3–93 ms (5,6–38,8 en la última pasada) | alta |
| Memoria tras cerrar la cola de 2.000 con `List` | 72–93 MB, desde unos 70 antes de abrirla | alta |
| Scroll de la cola, mediana: propia / `List` | 8,3–11,1 ms / 17–32 ms | alta |

La versión del icono solo con SwiftUI está en `experimento/fase-8-swiftui-ecualizador`.

## Comprobado

- `swift test`: 808 pruebas en verde. Con la máquina muy cargada fallan a veces las de `LibraryPagesTests` y `LibraryAccountTests` que esperan un tiempo máximo; al repetir, pasan.
- Autotest completo de UIPreview, con la ventana detrás: 126 de 126. El del reproductor incluye el estado vacío, las animaciones a medias e interrumpidas, Suprimir e Intro en la cola, y Escape con el foco en la cola, sin foco, a pantalla completa y en el campo de Buscar.
- **Con la app delante** (`PRESTO_SELFTEST_FRONT=1`), el autotest del reproductor entero y además `PRESTO_SELFTEST_ONLY=front`: clic para elegir fila en la cola, flechas, Suprimir y doble clic; reordenar arrastrando con el arrastre del sistema (de la 1 a la 4); el «…» de la cápsula desplegado, con «Ir al artista»; Escape con ese menú abierto, que cierra solo el menú; y en la pantalla completa de macOS, que cierra la cola y, sin nada que cerrar, saca a la ventana. El sistema no pita (contado por código, no de oído).
- **Barras de «sonando» con un cambio real de app**, al pausar, al reanudar y con la ventana minimizada: capturas cada 70 ms, miradas, sin saltos.
- **En Presto.app con una canción del historial** (Mac silenciado): el volumen puesto antes de que exista el motor es el que tiene al sonar; se encuentran el álbum y el artista de la canción; la cápsula, la cola y la letra se ven bien con datos de verdad.
- Captura de Presto.app sin nada cargado: la cápsula está, con todo en gris y el hueco de la carátula, y el cristal deja ver las carátulas de debajo. Sobre una carátula muy clara, los iconos desactivados contrastan poco.

## Pendiente de medir

Con `PRESTO_SELFTEST_ONLY=player`, comparando `376d412` con esta rama y la máquina tranquila:

- Progreso con `Slider`, a dos repintados por segundo: «sonando y a la vista».
- Cola de 2.000 con `List`: abrirla, scroll y memoria con ella cerrada. Las cifras de arriba son peores que las de la lista propia.
- Un `Menu` por fila: repetir el scroll sin él.
- Cambio de canción con la cola abierta y con la cola cerrada pero aún creada (se conserva 60 s).
- `.numericText()` con el ratón sobre el progreso: una animación por segundo.
- Animaciones de paneles y canción: fotogramas perdidos.

## Sin comprobar y riesgos

- **Los atajos (Espacio, ⌘→, ⌘↓) con la app delante, en la última versión de la prueba.** Pasaron en una ejecución y fallaron en las siguientes. La causa que encontró la auditoría está en la prueba: teclas hechas a mano a las que los menús de SwiftUI no siempre responden, y `NSMenu.update()`, que deja sus órdenes desactivadas. Se ha corregido igual que allí, pero ya sin poder repetirla delante. En la rama de la auditoría esos atajos pasan.
- El ratón físico: los clics y las teclas de las pruebas entran por la cola de eventos de la app, no por el sistema.
- Escape con un aviso abierto: probada la lógica.
- Que el botón invisible de Escape no reciba el foco con «Acceso total por teclado».
- Las órdenes de biblioteca del «…» con la cuenta real: probadas con respuestas inventadas.
- El parecido del estado vacío con Música: no se ha comparado con la app abierta.

## Al fusionar

- `trabajo/fase-8-auditoria` pasa la cola y la letra a `.inspector`. Aquí la cola solo se funde, sin desplazarse, para no sumar otro movimiento al del sistema. Su `closePanel()` y `EscapeKey` conviven. Hay que ajustar las esperas y posiciones de `PlayerSelfTest`.
- Esa rama cambia `floatingGlass` y ya usa `Slider` en la letra a pantalla completa. Con ella, `PlaybackLine` sobra.
- Archivos compartidos tocados: `RootView.swift` (un comentario y la línea de `EscapeKey`), `Navigation/RootModel.swift` (qué se abrió último), `Navigation/UIAutomation.swift`, `Search/SearchModel.swift` y `Search/SearchPage.swift` (si el campo tiene el foco), `Support/L10n.swift`, los dos `Localizable.strings` y `UIPreview/SelfTest.swift`.

- `trabajo/fase-8-caratulas` para sus animaciones con el mismo criterio (ventana a la vista, app delante, un segundo). Conviene unir su `MotionSettings.treatsAppAsActive` con `UIAutomation.isAppActive`, que hacen lo mismo en las pruebas.
- Sin el botón de AirPlay, los de letra y cola quedan 36 puntos más a la derecha: cuenta para las coordenadas de `PlayerSelfTest` y `LyricsSelfTest`.

## Bloqueo al acabarse una canción

Fallo de la fase 2, en `PlaybackSchedule.following` (`Player/PlaybackClock.swift`): con una de cada dos
canciones, el redondeo dejaba la fecha del final una millonésima antes de la duración, el calendario
devolvía esa misma fecha sin parar y `TimelineView` bloqueaba la app al 100 % de procesador. Ahora
ninguna fecha puede ser igual ni anterior a la que se acaba de dar.

- Reproducido en UIPreview, y cubierto por una prueba del reloj y por el autotest, que deja acabarse ocho canciones.
- **En la app real no se ha visto**: cinco finales de la misma canción sin el arreglo y ningún bloqueo. El código es el mismo, así que no se descarta. Falta repetirlo con dos canciones en la cola y con el arreglo.
- La letra no tiene calendario propio; a pantalla completa usa este.

## Cambios tras la verificación

Un verificador independiente revisó la rama. Lo que encontró y cómo ha quedado:

| Hallazgo | Arreglo |
|---|---|
| Aviso «Application performed a reentrant operation in its NSTableView delegate», 6 veces por autotest y no «tres o cuatro» | Sale al cambiar toda la cola de golpe si `List` intenta conservar filas. El título de en medio pasa a ser una fila nueva, y «a continuación» se vacía y se llena en dos pasos seguidos. Lo primero, que propuso el verificador, no cubría barajar: con 1.990 entradas salía en unas 10 de cada 40 barajadas; ahora, en ninguna. El autotest falla si vuelve |
| Las filas de la cola habían perdido la duración, y este documento no lo decía | Recuperada |
| Un paso de VoiceOver saltaba una décima parte de la canción | Pasos de segundos |
| La canción de la cápsula era un elemento desconocido para VoiceOver | Es texto |
| Si la canción cambiaba durante un arrastre, al soltar se saltaba en la nueva | El arrastre se cancela; también en la letra a pantalla completa |
| Pruebas que no protegían | El autotest comprueba que la lista se mueve al avanzar; «Reducir movimiento» se prueba en `PlayerMotion`; la letra tiene que pedirse exactamente una vez |
| Nada paraba las barras con la ventana oculta | Se paran |
| Escape no salía de la pantalla completa de macOS | Se suelta la tecla |
| La app se bloqueaba al acabarse una canción (hallado después, ver arriba) | El reloj no repite instante |

## Cómo deshacerlo

Cada cambio es un commit: cápsula `b6200b7`, icono `b1fa12e`, progreso `c9135b5`, cola y animaciones
`4103892`, accesibilidad `ce85eb2`, «Reducir movimiento» `768a210` y Escape, el commit que añade `EscapeKey.swift`. Lo posterior a la verificación va
también en un commit por cambio. Se revierten del último al primero.
