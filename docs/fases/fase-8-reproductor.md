# Fase 8 · Reproductor y cola

Rama `trabajo/fase-8-reproductor`, 30-12-2026. Carpetas `PrestoUI/Player/` y `PrestoUI/Queue/`.

## Qué cambia

| Pieza | Antes | Ahora |
|---|---|---|
| Cápsula | Aparecía con la primera canción | Siempre a la vista. Vacía: transporte, letra y cola desactivados, hueco de la carátula y sin progreso. Son las mismas vistas con valores vacíos, así que la primera canción no mueve nada |
| Icono de «sonando» | Cuatro barras | Tres barras con animación fija, como Música en macOS |
| Progreso | Línea dibujada y gesto propio | `Slider` del sistema, con tirador solo al pasar el ratón, arrastrar o tener el foco. Salta una vez, al soltar |
| Cola | Lista, arrastre, selección y autoscroll propios | `List` con `onMove`, `onDelete`, `contextMenu(forSelectionType:)`, y un `Menu` «…» en cada fila en vez del botón ✕ |
| Volumen | Desaparecía si no se podía controlar | Siempre en su sitio, desactivado si aún no se sabe |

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
| `Player/EqualizerIcon.swift` | `NSView` con tres `CALayer` | Ningún símbolo del sistema tiene tres barras que suban y bajen, y las animaciones continuas de SwiftUI trabajan por fotograma | 0,1–0,3 ms de procesador por segundo, frente a 28–185 |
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
| Barras de «sonando» | Core Animation, 10–30 Hz | Quietas |

La letra no tiene transición en esta rama.

## Accesibilidad

Cubierto en el código:

- **VoiceOver.** La canción es un elemento: título, artista y álbum, con valor «Sonando», «En pausa» o «Cargando»; vacía dice «No suena nada». Aleatorio, repetir, letra, cola y volumen son conmutadores con valor; repetir distingue «Todas las canciones» y «Una canción». El progreso dice «1:23 de 3:45» y el volumen, el porcentaje. Cada entrada de la cola es un elemento que se activa para reproducir y lleva su menú como acciones.
- **Teclado.** Todo son controles del sistema. «Mover arriba» y «Mover abajo» sustituyen al arrastre. Suprimir quita, Intro reproduce y Escape cierra lo último abierto desde cualquier sitio de la ventana (ver «Escape»).
- **Texto.** Estilos del sistema; los iconos, la cápsula y las filas crecen con `@ScaledMetric`. Los títulos largos se cortan en una línea, como antes.
- **Vista.** Con «Reducir transparencia» la cápsula es opaca y con borde (código propio: Apple solo promete adaptar los componentes estándar). Con «Diferenciar sin color», lo encendido lleva fondo. Con «Aumentar contraste», los iconos secundarios pasan a primarios.

Hay pruebas de los textos que se leen, de mover entradas y de la altura de fila. **No se han visto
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
4. Sin nada abierto no hace nada, y la ventana se queda la tecla para que el sistema no pite.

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

- `swift test`: 790 pruebas en verde. Con la máquina muy cargada fallan a veces las de `LibraryPagesTests` y `LibraryAccountTests` que esperan un tiempo máximo; al repetir, pasan.
- Autotest completo de UIPreview, con la ventana detrás: 106 de 106. El del reproductor incluye el estado vacío, las animaciones a medias e interrumpidas, Suprimir e Intro en la cola, y Escape con el foco en la cola, sin foco, a pantalla completa y en el campo de Buscar.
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

- **Aviso del sistema** «Application performed a reentrant operation in its NSTableView delegate. This warning will become an assert in the future», tres o cuatro veces por autotest al cambiar la cola. No salía con la lista propia. Sigue saliendo al quitar por separado mis dos observadores (scroll y cambio de cola), así que apunta a la propia `List`; la causa exacta no está encontrada.
- Reordenar arrastrando: probada la lógica, no el gesto. El autotest no simula el arrastre porque una sesión real seguiría al ratón del usuario.
- Clic para elegir una fila de la cola: el autotest la elige a través de la lista, porque con la ventana inactiva no la elige el clic.
- Atajos y clics reales con la app delante.
- Escape con un aviso, un menú o una ventana emergente abiertos: del aviso está probada la lógica; de los menús, nada (reciben el teclado antes que la ventana).
- Que no se oiga el pitido: probado que la ventana acepta la tecla, no escuchado.
- Que el botón invisible de Escape no reciba el foco con «Acceso total por teclado».
- Escape con la ventana en pantalla completa de macOS.
- El parecido del estado vacío con Música: no se ha comparado con la app abierta.
- En la app real el volumen sale desactivado hasta la primera canción, porque el motor se crea con ella.
- «…» y AirPlay de la cápsula siguen desactivados en la app real: nadie conecta `showMore` ni `showOutput`.

## Al fusionar

- `trabajo/fase-8-auditoria` pasa la cola y la letra a `.inspector`. Aquí la cola solo se funde, sin desplazarse, para no sumar otro movimiento al del sistema. Su `closePanel()` y `EscapeKey` conviven. Hay que ajustar las esperas y posiciones de `PlayerSelfTest`.
- Esa rama cambia `floatingGlass` y ya usa `Slider` en la letra a pantalla completa. Con ella, `PlaybackLine` sobra.
- Archivos compartidos tocados: `RootView.swift` (un comentario y la línea de `EscapeKey`), `Navigation/RootModel.swift` (qué se abrió último), `Navigation/UIAutomation.swift`, `Search/SearchModel.swift` y `Search/SearchPage.swift` (si el campo tiene el foco), `Support/L10n.swift`, los dos `Localizable.strings` y `UIPreview/SelfTest.swift`.

## Cómo deshacerlo

Cada cambio es un commit: cápsula `b6200b7`, icono `b1fa12e`, progreso `c9135b5`, cola y animaciones
`4103892`, accesibilidad `ce85eb2`, «Reducir movimiento» `768a210` y Escape, el commit que añade `EscapeKey.swift`. Se revierten del último al primero.
