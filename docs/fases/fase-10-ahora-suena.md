# Fase 10: «Ahora suena» desde la carátula

La carátula de la cápsula abre «Ahora suena», que sube desde el borde de abajo de la ventana hasta cubrirla y baja por donde vino. Rama `trabajo/fase-10-caratula-ahora-suena`.

## Qué abre la carátula

| Antes | Ahora | Por qué |
| --- | --- | --- |
| El minirreproductor | «Ahora suena», con la letra si la canción puede tenerla y con la cola si no | Lo ha pedido el dueño: quiere ver al pasar el ratón que la carátula abre «Ahora suena», y no el minirreproductor |

El minirreproductor sigue en el menú Ventana, con su atajo, y en el botón de dentro de «Ahora suena».

Con el ratón encima, o con el foco del teclado, la carátula se oscurece y enseña dos flechas en diagonal (`arrow.down.left.and.arrow.up.right`), con las medidas de Música. El velo es negro al 55 %: el blanco se distingue también sobre una carátula blanca. Es una vista aparte (`NowPlayingCover`): pasar el ratón no repinta la cápsula.

## Cómo se mueve

`NowPlayingMotion`. Como en los paneles, todo se coloca una sola vez y lo mueve el servidor de ventanas de principio a fin. Lo que no es evidente:

- **Una sola capa.** SwiftUI reparte una vista en muchas capas, al lado de las de la página. «Ahora suena» va en un `NSHostingView` propio, y se mueve el que lo contiene.
- **Nunca se ve cómo queda antes de empezar.** Una animación de Core Animation sin `fillMode` enseña un fotograma con la colocación final: medido con capturas seguidas. Todas llevan `.both`.
- **La página cambia cuando no se ve.** Esconderla, esconder su barra de herramientas y quitar el hueco del panel lateral se hacía al pulsar. Ahora, cuando la hoja ya la tapa; y al cerrar, antes de empezar a destaparla. Para VoiceOver, en cambio, el cambio es al pulsar.
- **La barra de herramientas está por encima de todo.** Se recorta por donde va el borde de la hoja, como si esta le pasara por delante, y tapada se esconde entera. Antes se quitaban los botones: al volver, el sistema los enseñaba creciendo, y montarlos retrasaba el cierre. Los semáforos no se mueven.
- **Los controles de arriba de «Ahora suena» suben con ella** y al llegar pasan a la barra de título, al mismo sitio: es donde se pueden pulsar. Puestos ahí desde el principio, saldrían sueltos y apartarían los botones de la página.
- **Lo que hereda de la ventana.** La vista propia recibe el entorno de SwiftUI entero, menos si hay un lector de pantalla: cada vista de AppKit lo sabe por su cuenta, y con lo de fuera VoiceOver no encontraba nada dentro una de cada dos veces.
- **The X and the mini player button work as soon as they are seen.** While it rises, the sheet is an image moved by the window server, and a click would land somewhere else: what counts is where each button is seen at that moment (`RisingButton`). The X turns the sheet around, like Esc; the other one changes windows, as it does at the top.
- **Changing your mind halfway** goes on from where the sheet is, at the speed it has: the path is a spring without bounce worked out here (`SheetTravel`), so its place is always known. The window server goes on with the old motion until the new one reaches it. A turn that started at once was already braking by then, and the sheet stepped back, sometimes by tens of points: 9 of 50 turns seen with delivery held up by 5 to 25 ms. So a turn repeats the old path for its first 33 ms, and it does not matter when in that time it is picked up: 0 of 50.

No sirve `CATransition` de tipo `moveIn` o `reveal` sobre la ventana, que sería una línea: funde a la vez las dos imágenes y deja ver el escritorio a través de la página, y los semáforos viajan con la hoja.

Con «Reducir movimiento», el fundido de siempre.

## La etapa se avisa ya puesta

`@Observable` avisa antes de guardar el valor. SwiftUI suele repintar más tarde, pero si tiene otra transacción pendiente la vuelca en ese mismo aviso, y pinta con lo de antes. Pasaba en unos arranques y en otros no: al llegar la hoja, el hueco que el panel deja en la barra de título no se enteraba, y el volumen quedaba corrido 270 puntos. `NowPlayingMotion.stage` guarda primero y avisa después. El hueco, además, lo quita y lo pone ella misma a la vez que esconde la barra: el volumen y el hueco los pintan dos árboles de SwiftUI distintos, y podían no ir en el mismo fotograma.

A los paneles les pasaba lo mismo con lo que cambia en `RootModel` mientras se mueven: la cola podía quedarse cerrada con su hueco puesto. Al final de cada cambio se vuelve a avisar (`RootModel.tellPanels`), ya con todo guardado.

## El cierre, por debajo de 150 ms

Casi todo lo que tarda un cierre es colocar y repintar lo que hay debajo antes de que salga el primer fotograma. Medido quitando las piezas de una en una:

| Qué | Cuánto | Ahora |
| --- | --- | --- |
| Encender otra vez los controles de la página | 20–30 ms | La página se esconde entera en vez de apagarse, y enseñarla no la repinta |
| Montar otra vez la letra del panel | De 40 a 75 ms en uno de cada tres cierres | Se queda montada y quieta, sin seguir la música. Si cambia la canción, se quita |
| Barra de herramientas, hueco del panel, foco y VoiceOver | Menos de 10 ms cada uno, dentro del ruido | Igual |

Antes y ahora, alternados en la misma tanda, con el Mac para él solo (release, quince cierres de cada, de la orden a tenerlo todo colocado; mediana y el peor):

| | Antes | Ahora |
| --- | --- | --- |
| La página sola | 100 · 120 ms | 90 · 108 ms |
| Con el panel de la letra | 91 · 164 ms | 94 · 101 ms |
| Con la cola | 111 · 127 ms | 103 · 112 ms |

Falta la entrega al servidor de ventanas, de 3 a 19 ms más.

## Con ⌘, en su propia ventana

También lo ha pedido el dueño: es lo que hace Música. Con el ratón encima, al pulsar ⌘ el símbolo pasa a ser un cuadrado con una flecha (`arrow.up.right.square`) y la ayuda dice «Abrir en una ventana nueva». El teclado solo se mira mientras el ratón está encima (`CommandKeyReader`). Para VoiceOver es una acción de la carátula.

La ventana (`NowPlayingWindow.swift`) enseña lo mismo que la de dentro, y la principal se queda como está:

- **Una sola.** Otro ⌘ clic la trae delante. Cerrada no existe: ni vistas ni estado.
- **Sitio y tamaño**, los que le dejó el usuario. La primera vez, en el centro y entera. Lo lleva `WindowPlacer`, el del minirreproductor.
- **Cada ventana elige letra o cola.** La letra es una sola para todas, y ahora se sabe qué ventanas la enseñan (`LyricsModel.viewers`): se suelta al cerrar la última. Antes, cada una miraba si la otra la tenía puesta, y el minirreproductor la volvía a pedir cuando la principal la soltaba.
- **El «…»** lleva las mismas órdenes que en el minirreproductor: aquí tampoco hay dónde abrir una página.
- **Sus cierres no llevan el modelo.** El deslizador del sistema guarda los suyos después de cerrar la ventana, y con ellos se quedaba vivo el estado entero. Hay una prueba.

## Comprobar

`PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=now-playing swift run -c release UIPreview` abre y cierra con la página sola, con el panel de la letra y con la cola, y mira en capturas seguidas que la hoja va de un borde al otro sin saltos ni nada suelto. También abre, estira, cierra y reabre la ventana aparte. Y comprueba que los controles de arriba quedan en el mismo sitio con un panel abierto, sin él y con la página recién abierta. Con `PRESTO_SELFTEST_SHOTS=carpeta` las guarda.

De la orden al primer movimiento, en capturas, con el Mac ocupado compilando (release, tres veces cada una, antes de lo de «El cierre, por debajo de 150 ms»):

| | Abrir | Cerrar |
| --- | --- | --- |
| La página sola | 61–75 ms | 93–143 ms |
| Con el panel de la letra | 62–87 ms | 102–117 ms |
| Con la cola | 59–78 ms | 119–135 ms |
