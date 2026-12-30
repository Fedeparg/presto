# Fase 8: canciones, álbum y artista

Rama `trabajo/fase-8-paginas`, desde `fase-8-interfaz` (`376d412`). Cuatro cosas que pidió el usuario tras probar la app: doble clic para reproducir, artista pulsable en el álbum, botón de reproducir en el artista y favoritos. Después se añadieron dos reglas para todo: animaciones y accesibilidad como en el cliente oficial.

| Commit | Qué |
| --- | --- |
| `93c4419` | Doble clic a ritmo humano |
| `0ce2e18` | Artista del álbum pulsable |
| `4e225fe` | Botón grande de reproducir del artista |
| `3fa110b` | Favoritos en canciones y artistas |
| `9dddfd2` | Accesibilidad y animaciones |
| `72984d8`, `d375afd`, `b469452` | Traídos de `fase-8-interfaz`: pruebas en segundo plano |

Todo es SwiftUI. Las excepciones de AppKit están contadas más abajo.

## 1. Doble clic

Ya existía, pero solo funcionaba si los dos clics llegaban casi a la vez. Con un ratón de verdad pasan entre 60 y 420 ms, y ahí fallaba siempre.

| Causa | Prueba en la vista previa |
| --- | --- |
| `TapGesture(count: 2)` caduca entre 300 y 330 ms; el sistema da 500 por defecto y deja cambiarlo | Confirmada. Un solo `TapGesture` y el plazo del sistema (`DoubleTapDetector`) |
| El gesto estaba en una vista de fondo que se repintaba al seleccionar | En el fondo, 0 de 10 si algo preguntaba qué hay bajo el ratón entre los dos clics; en la fila, 10 de 10 |
| La lista volvía a pedir el foco con el primer clic | **Sin confirmar.** Quitando solo esa guarda, en segundo plano siguen saliendo 12 de 12. Se deja porque pedir un foco que ya se tiene no sirve de nada |
| La hora se tomaba al atender el clic, no al darlo | Confirmada en la segunda ronda: con la app atascada entre los dos clics se perdía siempre |

Los tres primeros arreglos juntos pasaron de 0 a 12 de 12, casi siempre: el verificador contó 179 de 180. El que faltaba lo explica la última causa (más abajo).

Un clic selecciona en el acto, sin esperar a ver si viene otro. Intro reproduce la seleccionada.

La cola (`Queue/QueuePanel.swift`) sigue usando `SpatialTapGesture(count: 2)`, con el mismo límite de unos 300 ms. No es de esta pieza; cómo cambiarlo está en «Cambios tras la verificación».

## 2. Artista del álbum

Es un botón con aspecto de texto que se subraya con el ratón encima. Con varios artistas, hay un enlace para cada uno. En uno de la biblioteca, al artista del catálogo si se sabe cuál es y, si no, a sus álbumes guardados. Los recopilatorios se quedan en texto.

En la biblioteca de prueba (unos 800 álbumes) se encuentra el artista en alrededor del 97 %, casi siempre por nombre exacto y alguna vez contenido en el nombre. En el resto no.

## 3. Reproducir en el artista

Suena lo que Apple da en la relación `default-playable-content`, que es lo que usa su web: casi siempre una emisora `ra.a-<id>` de clase `artistOnly`, es decir, canciones solo de ese artista elegidas por Apple. De 124 artistas, 108 daban una emisora y 16 un álbum. Responde a la duda del usuario: no es la lista de canciones principales, y el orden no se controla.

- Que Música en macOS haga lo mismo es una deducción a partir de su web. No se ha comprobado.
- La relación no está documentada. Si no llega, suena la emisora del artista (`station`, documentada) y, si tampoco, las canciones más escuchadas que ya trae la página. Solo falta el botón si no hay nada que reproducir.
- Como toda emisora, en la barra aparece «EN DIRECTO» y sin anterior ni siguiente. Ya era así con las demás emisoras (`PlayableMapper.nowPlaying`).

## 4. Favoritos

La estrella está a la izquierda de la canción. Sale siempre en las favoritas; en las demás, con el ratón encima o seleccionada. En el artista, al lado de reproducir.

**De dónde sale el estado.** La sincronización no lo trae. Se pregunta a `GET /v1/me/ratings/songs?ids=…`:

- Una petición por cada tramo de 300 canciones de la página, cuando aparece la primera fila del tramo. 300 identificadores: unos 300 ms y 898 bytes.
- Si en el tramo hay música que no está en el catálogo (la que sube el usuario), otra más a `library-songs`.
- Las listas de la biblioteca enseñan primero 100 canciones y luego todas, así que el primer tramo puede preguntarse en dos veces.
- Lo guardado se pinta enseguida; la respuesta corrige después. Nada espera a la red.
- Vale 10 minutos. Si falla, no se insiste en 30 segundos y se queda lo que se sabía.
- Se guarda en la tabla `libraryFavorite`, la misma que ya miraban el menú y el editor. Así los tres dicen lo mismo y se puede desmarcar algo marcado en otro dispositivo.
- Una respuesta que Apple preparó antes de que el usuario marcara algo no lo deshace.

**Marcar** va por el editor de siempre: cambia en el acto y, si Apple lo rechaza, vuelve atrás con aviso. Se ha añadido el tipo `artists`, solo con identificador de catálogo: a `library-artists` Apple responde 400. Con la edición apagada se ve el estado y no se puede tocar.

En las rejillas, el menú de un artista no ofrece marcarlo: ahí no se ha preguntado si lo es y podría mentir.

## Animaciones

Todas con curvas del sistema, sin duraciones propias. Con «Reducir movimiento», solo fundidos. En reposo no se ejecuta nada por fotograma.

| Qué | Con qué |
| --- | --- |
| Estrella vacía ↔ llena | `contentTransition(.symbolEffect(.replace))`; un salto (`.bounce`) solo al marcarla aquí |
| Aparición de la estrella | Fundido, `.snappy` |
| Número ↔ reproducir ↔ barritas | Fundido, `.snappy` |
| Reproducir ↔ pausa, en la fila y en el artista | `.symbolEffect(.replace)` |
| Seleccionar una fila | Nada, a propósito: tiene que responder en el mismo fotograma |

## Accesibilidad

El autotest lee el árbol de accesibilidad de la propia app, que es lo que recibe VoiceOver. No hace falta permiso ni ponerse delante.

| Qué | Cómo queda | Comprobado |
| --- | --- | --- |
| Canción | Un elemento: «Título, artista»; valor «4 minutos y 37 segundos, explícito, favorito, sonando» | Árbol y pruebas |
| Reproducir | Acción por defecto, la misma del doble clic; Intro con la fila seleccionada | Árbol y autotest |
| Marcar, reproducir a continuación, añadir al final | Acciones con nombre | Marcar, ejecutada desde el árbol; las otras dos, que están |
| Resto del menú (biblioteca, playlists) | Menú contextual de la fila | No comprobado con VoiceOver |
| Estrella del artista | Conmutador con valor | Árbol |
| Artista del álbum | Enlace «Ir al artista X» | Árbol |
| Botón grande | «Reproducir X» | Árbol |
| Nombre, título y secciones | Cabeceras. Las secciones con «Ver todo» se anunciaban solo como botón (`ShelfView`) | Árbol |
| Control por voz | Basta el título de la canción o el texto que se ve | No comprobado |
| Sin depender del color | Estrella llena o vacía; barritas en la que suena; fila elegida con rasgo de seleccionada | Capturas y árbol |
| «Aumentar contraste» | Sin tinte de carátula en el fondo, texto de la fila elegida en blanco pleno, más oscuro bajo el nombre del artista | No visto: no se tocan los ajustes del sistema |
| «Reducir transparencia» | La resuelve el cristal del sistema | No visto |
| Foco | Sin fila elegida se ve el marco del sistema; con ella, la propia fila | No visto: necesita la app delante |

**Tamaño del texto: hoy no hace nada en macOS.** Los textos usan estilos del sistema (`.body`, `.subheadline`…) y las medidas, `@ScaledMetric`; las filas crecen con ellos, todas por igual para que la lista perezosa siga calculando su alto. Pero en macOS 26 `dynamicTypeSize` no cambia ni los estilos ni `@ScaledMetric`: medido con un programa aparte, 100 puntos siguen siendo 100 y el mismo texto mide 73 × 16 en `large`, `xxxLarge` y `accessibility3`. Está preparado por si Apple lo activa. Para ofrecer texto grande hoy haría falta un ajuste propio.

## AppKit que queda en mi pieza

| Dónde | Qué | Por qué |
| --- | --- | --- |
| `Support/DoubleTap.swift` | `NSEvent.doubleClickInterval`, una lectura | SwiftUI no da el plazo del doble clic del usuario, y su `TapGesture(count: 2)` caduca a 300–330 ms |
| `Support/DoubleTap.swift` | `NSApp.currentEvent` y su `timestamp`, una lectura por clic | `TapGesture` no dice cuándo se dio el clic, solo avisa al atenderlo. Si el evento en curso no es un clic, se usa la hora actual |
| `Components/TrackRowView.swift` | Un `NSColor` para `EqualizerIcon` | Lo pide esa vista, que es de `Player/` |
| `Pages/DetailPage.swift`, `Pages/ArtistPage.swift` | `Color(nsColor: .windowBackgroundColor)`, dos usos | SwiftUI tiene ese fondo como estilo, pero no como `Color`, y aquí se mezcla con otro |

Ninguna vista de AppKit. `UIPreview/AccessibilityTree.swift` también usa AppKit, solo en las pruebas.

## Cambios tras la verificación

Segunda ronda, con lo que encontró un verificador independiente y dos decisiones del usuario.

| Commit | Qué |
| --- | --- |
| `7bc23ea` | El buscador pedía el foco en cada selección. La guarda de las listas de canciones y del buscador es ahora una sola (`ListFocus`), con prueba. La cola tiene la suya: ver «Foco en la cola» |
| `2293e27` | Orden de favorita para el menú: `RootModel.favoriteCommand` y `FavoriteMenuItem` |
| `29d7aec` | El autotest exige otra vez que solo quede una fila marcada |
| `051946b` | Lo marcado entre dos peticiones de favoritos no se pregunta en la segunda |
| `c6ac319`, `52144c9`, `d21392f`, `e44bb95` | Botón del artista: reserva documentada y pausa también con un álbum |
| `f1bc32e` | La duración con palabras solo se calcula cuando alguien la lee |
| `bbc788c`, `0270583`, `c3d5f7f` | Un enlace por artista |
| `4e8d292`, `460728a` | Álbumes sin canciones |
| `e829fce` | El doble clic cuenta con la hora de los clics |

**Favorita con el teclado.** `FavoriteMenuItem(root: root)` es el elemento de menú: «Favorito» o «Quitar de favoritos» para la canción seleccionada en una lista o en el buscador, desactivado sin selección. `PrestoCommands` ya tiene ese `root` por `@FocusedValue`. No lleva atajo: [la guía de Música](https://support.apple.com/guide/music/keyboard-shortcuts-mus1019/mac) no tiene ninguno para esto. Hasta que se ponga en la barra de menús no hay acceso por teclado sin VoiceOver.

**Guarda del foco.** La pérdida de clics no se puede provocar en segundo plano, así que la prueba es de la regla: falla si `ListFocus` pide el foco teniéndolo. No comprueba que cada lista la use, y la cola no la usa.

**Leer favoritos: `inFavorites`.** Es el atributo documentado de artistas, canciones, `library-songs` y `library-albums`: «si el identificador de catálogo está en los favoritos de la persona».

| Comprobación | Resultado |
| --- | --- |
| Catálogo sin token de usuario, con `extend=inFavorites` o `fields[artists]=…,inFavorites` | 200 y no llega. Un `extend` inventado también da 200: que lo acepte no dice nada |
| Respuestas de la cuenta ya guardadas por la app, sin pedirlo | No está en ninguna de las 1.824 `library-songs` |
| Pedirlo con el token de usuario | **Sin comprobar**: el token solo lo consigue la app firmada, y en esta ronda no se podía abrir |

Se deja `ratings`, que funciona con canciones en la cuenta real. Cambiarlo a ciegas podría apagar las estrellas sin dar ningún error. Además, las páginas del catálogo se piden hoy sin token de usuario: para que llegara habría que mandarlo en ellas. Queda por hacer, con la app firmada y solo lectura:

- `GET /v1/catalog/{tienda}/artists/{id}?extend=inFavorites`, con `Music-User-Token`. Si llega, va en la petición de la página y se quita `ratings/artists`, que no está documentada.
- `GET /v1/me/library/songs?limit=100&extend=inFavorites`. Si llega, la sincronización traería las de todas las canciones sin peticiones nuevas. Sustituiría a los tramos de 300, unas 11 peticiones por recorrer la lista entera cada 10 minutos, pero lo marcado en otro dispositivo no se vería hasta releer las canciones.

**Carrera en `FavoriteFeed`.** Lo que hay que pedir se calculaba una vez para varias peticiones seguidas. Marcando algo mientras se esperaba a la primera, la segunda lo preguntaba igual y una respuesta atrasada lo desmarcaba. La prueba nueva fallaba antes del arreglo. También hay pruebas de dos y tres pulsaciones antes de que Apple conteste (202/202, 500/202, 202/500, 500/500 y 500/202/202); esas ya pasaban.

**Botón del artista.** `station` llegó en 124 de 124 artistas del catálogo público, así que la reserva casi siempre será una emisora. La reserva actúa cuando el dato no llega en la página y, desde la tercera ronda, también cuando llega pero no suena. La marca de lo que suena va por canción y el botón la buscaba por el álbum; ahora lo que se pone desde una tarjeta lleva también la marca de la tarjeta (`MediaCard.markID`) mientras dure su cola. Con un álbum que aún no se ha descargado, el botón cambia a pausa cuando llegan sus canciones; la barra sí responde en el acto.

**Varios artistas.** El catálogo los da por separado: de 96 álbumes, 20 tenían varios, y en los 20 estaban todos los nombres en la firma. En la biblioteca, «A y B» es un artista más con el número de catálogo de uno de ellos: uno de cada cinco álbumes. Se separa solo si ese artista está también suelto con el mismo número, que pasa en más de la mitad de ellos. En los demás no se sabe si es un grupo: el enlace anuncia la firma entera.

**Duración con palabras.** Es un `FormatStyle` dentro de `Text`, y SwiftUI no lo aplica hasta que alguien lee el valor: 0 veces antes de encender la accesibilidad y 5 al leer 5 filas.

**Doble clic perdido.** Reproducido: si la app se atasca entre los dos clics, atiende el segundo tarde y parecían dos clics lentos. Ahora se usa la hora del propio clic. Es la explicación más probable del 1 de 180, que salió con la máquina cargada; no se puede demostrar que fuera ese. Con el arreglo, una ráfaga de 480 (60, 150, 300 y 420 ms; sobre el título, el hueco y la duración) no pierde ninguno. Se repite con `PRESTO_DOUBLE_CLICKS=480 PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=pages`.

**Doble clic en la cola.** Un solo gesto en lugar de los dos `SpatialTapGesture` de `QueueRows`, con el detector compartido por todas las listas:

```swift
.simultaneousGesture(SpatialTapGesture(coordinateSpace: .queueViewport).onEnded { tap in
    let entry = panel.entry(at: tap.location)
    let target = entry.map { AnyHashable($0.id) } ?? AnyHashable("cola vacía")
    if DoubleTapDetector.shared.tap(on: target, at: DoubleTapDetector.clickTime, within: DoubleTapDetector.systemInterval) {
        if let entry { player.playEntry(entry.id) }
    } else {
        panel.selection = entry?.id
    }
})
```

`onTap(select:doubleTap:)` no sirve ahí porque no dice dónde se ha pulsado, y la cola deduce la fila por la altura.

**Foco en la cola.** `QueueKeyboard` (`Queue/QueuePanel.swift`, línea 206) hace `isFocused = new != nil` en cada cambio de selección, así que vuelve a pedir el foco teniéndolo. No es de esta pieza; al fusionar basta con:

```swift
.onChange(of: panel.selection) { _, new in
    if new == nil { isFocused = false }
    ListFocus.follow(selection: new, isFocused: isFocused) { isFocused = true }
}
```

**Álbumes sin canciones.** Al añadir a una playlist una canción de fuera, Apple apunta también su álbum, vacío: pasa en muy pocos, siempre con el título del álbum de una canción que solo está en una playlist. No salen en la lista, «Añadido recientemente», el artista, el total, el índice ni el buscador, y se ofrecen para añadir. El filtro está en las consultas de `LibraryStore`, no en la sincronización, que tiene que seguir contando lo que cuenta Apple. Mientras falten canciones por leer salen todos. Cuesta unos 0,3 ms en la lista entera (de 7,8 a 8,2, en depuración). Una canción añadida a una playlist ya no contaba como de la biblioteca hasta que Apple lo dice; ahora hay una prueba.

## Tercera ronda

Arreglos de la segunda verificación, en la rama `trabajo/fase-8-artista`.

- **Álbum recién añadido que desaparecía.** Añadido desde su tarjeta, sin sus canciones, se veía mientras era `local.…` y se escondía al confirmarlo Apple. Ahora, al añadirlo queda apuntado en `libraryAwaitedAlbum` (migración `v4-library-awaited-albums`) y no se da por vacío. La espera acaba cuando llegan sus canciones, o cuando las canciones guardadas cuadran con el total de Apple, sigue vacío y han pasado 10 minutos desde que se añadió, que es lo que ya se dejaba a las listas de Apple para enterarse. Va en la base de datos: cerrar la app no lo esconde.
- **Varios artistas que no caben en una línea.** Fluyen palabra a palabra (`WordFlow`, un `Layout`), con las comas pegadas al nombre. Se descartó un `Text` con enlaces: pierde el subrayado con el ratón encima y la carga anticipada. Las palabras de un nombre son un solo enlace para VoiceOver y el tabulador, que ocupa solo la primera.
- **Clic en A, en B y en A.** Reproducía A porque cada fila tenía su detector. Hay uno para todas las listas, que apunta también en qué fila fue el clic. Un clic en un botón de dentro de la fila no pasa por él y no corta el doble clic.
- **Botón del artista cuando algo falla.** Prueba por orden lo que dice Apple, su emisora y sus canciones populares. Sin permiso o sin suscripción no sigue probando. Si no suena nada, avisa. Hasta ahora ningún fallo de reproducción se enseñaba, solo se apuntaba en las medidas: el aviso nuevo, con el mismo cartel que los de la biblioteca, vale para cualquiera. También sale si se pulsa una tarjeta de la que no llega nada.
- **Nombre contenido en otro anterior.** En «Anabel y Ana» se enlaza a las dos.
- **Autotest.** Las comprobaciones sueltas de doble clic dicen el intervalo real, y si el banco entrega el segundo clic fuera de plazo, se repite en vez de fallar. Con cinco entregas tardías seguidas sí falla. Nueva: clic en A, en B y en A.

## Pruebas

De la primera ronda:

- `swift test --no-parallel`: 799 pruebas, todas pasan. Después solo se han tocado el nombre de una medida (13 pruebas de favoritos repetidas) y el ancho de una línea.
- Autotest de páginas (`PRESTO_SELFTEST_ONLY=pages`): «Todo correcto».
- Autotest entero, dos pasadas con la máquina muy cargada (carga 40). No ha salido limpio ninguna de las dos:
  - En la primera, 3 fallos del reproductor por la prueba: contaba las barritas a los 60 ms, cuando las de la fila anterior aún se están fundiendo. Ahora exige que la marca nueva esté ya y que después quede solo esa. En la segunda pasada, bien.
  - Uno distinto en cada pasada, los dos de las letras: «en pausa no se repinta nada» (la primera) y «con la letra a la vista» (la segunda; cambió la canción durante los 20 s que mide). Cada uno pasa en la otra pasada y con las letras solas. Parecen de la carga; la causa no está demostrada. Hay que repetirlo con el Mac tranquilo.
  - Con la app detrás no se prueban atajos ni barra lateral.
- App real con la cuenta, solo lectura: el botón del artista aparece y la página de Canciones pinta su estrella. Las primeras se preguntaron casi todas por el catálogo, y por la biblioteca la que no está en él; las favoritas volvieron en unos 300 ms y se guardaron. La estrella de un artista favorito no se ha visto con la cuenta real.

Nuevas: `DoubleTapTests`, `FavoriteMarksTests`, `TrackAccessibilityTests`, `FavoriteFeedTests` y casos en `ArtistHeaderTests`, `DisplayMapperTests`, `LibraryPagesTests`, `LivePagePlaybackTests`, `LibraryWriteTests` y `PageRequestTests`.

De la segunda:

- `swift test --no-parallel`: 817 pruebas, todas pasan.
- Autotest entero, dos pasadas en segundo plano con carga entre 7 y 15: 139 comprobaciones en cada una (en depuración; en Release son 129, porque las que cuentan repintados solo están en depuración) y ningún fallo. Los atajos y la barra lateral no se prueban con la app detrás.
- Una pasada suelta del reproductor, con la máquina a carga 48, falló en dos comprobaciones de la cola («cerca del borde la lista avanza sola» y «Añadir al final»). No se han repetido en las dos pasadas enteras. No se ha buscado la causa.
- Desplazamiento de la lista de 3.000, en depuración: medianas de 6,0 y 5,7 ms. No se ha medido la base a la vez, así que no dice si ha cambiado algo.
- Catálogo público, sin cuenta: la página de artista con `station` y los álbumes con varios artistas.

Nuevas: `ListFocusTests`, `FavoriteCommandTests`, `ArtistNamesTests` y casos en `FavoriteFeedTests`, `ArtistHeaderTests`, `LivePagePlaybackTests`, `DisplayMapperTests`, `LibraryQueryTests` y `LibraryEditTests`.

## Pendiente de medir

Con el Mac tranquilo, comparando `376d412` con esta rama.

| Cambio | Riesgo | Cómo medirlo |
| --- | --- | --- |
| La fila tiene más vistas: estrella, animaciones y accesibilidad | Tiempo por fotograma al desplazar 3.000 canciones | Autotest de UIPreview, «lista de 3000»: mediana, p95 y máximo |
| Lo mismo, dato suelto | En igualdad de condiciones no se ve que empeore: el verificador midió 5,0–5,5 ms de mediana tanto en la base como en la rama, en depuración | Igual, en Release las dos |
| `FavoriteMarks` y el registro de filas de `FavoriteFeed` | Memoria con toda la lista recorrida | Memoria del autotest antes y después de recorrerla |
| `loadFavorite` por fila que aparece | Hilo principal; el primero de cada tramo pide las filas de la página | `Metrics`, y una lista de 3.000 en frío |
| Petición de favoritos por tramo | Red y escritura en la base de datos | Intervalo `favorites.fetch` |

## Sin comprobar

- `inFavorites` con el token de usuario (arriba, con las dos peticiones que hay que hacer).
- El elemento de menú de favorita en la barra de menús: aquí no está puesto.
- El botón del artista sin `default-playable-content` contra Apple: llega siempre, así que la reserva solo se ha visto con datos de mentira. Tampoco se ha visto fallar una emisora de verdad.
- Marcar o desmarcar contra Apple desde esta rama. Un artista no se ha marcado nunca contra Apple: la petición es la misma que para las canciones con otro tipo, probada con un servidor de mentira.
- VoiceOver de verdad: se sabe qué recibe, no cómo suena ni en qué orden ofrece las acciones.
- Con la app delante: clics y teclado reales, foco, tabulador hasta la estrella, y el cristal y los colores con la ventana activa.
- Los ajustes de contraste, transparencia y movimiento, activados.
- Cómo se comporta exactamente Música con el botón del artista.

## Para decidir

- **Tamaño de texto.** ¿Un ajuste propio de tamaño de lista? Es la única forma de tenerlo hoy en macOS.
- **Emisoras de artista «EN DIRECTO».** No lo son; tocarlo es cosa del reproductor.

## Cómo deshacerlo

`git revert` del commit de cada punto. El de accesibilidad se apoya en el de favoritos: hay que quitarlo antes. Las estrellas guardadas se quedan en `libraryFavorite` sin estorbar.
