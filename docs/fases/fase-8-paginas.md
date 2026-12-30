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
| La lista volvía a pedir el foco con el primer clic; SwiftUI lo suelta y lo recupera, y pierde el clic que llega entre medias | 0 de 12 dobles clics antes; 12 de 12 después de los tres arreglos |
| El gesto estaba en una vista de fondo que se repintaba al seleccionar | En el fondo, 0 de 10 si algo preguntaba qué hay bajo el ratón entre los dos clics; en la fila, 10 de 10 |
| `TapGesture(count: 2)` caduca entre 300 y 330 ms; el sistema da 500 por defecto y deja cambiarlo | Un solo `TapGesture` y el plazo del sistema (`DoubleTapDetector`) |

Un clic selecciona en el acto, sin esperar a ver si viene otro. Intro reproduce la seleccionada.

La cola (`Queue/QueuePanel.swift`) sigue usando `SpatialTapGesture(count: 2)`, con el mismo límite de unos 300 ms. No es de esta pieza.

## 2. Artista del álbum

Es un botón con aspecto de texto que se subraya con el ratón encima. En un álbum del catálogo lleva al artista principal. En uno de la biblioteca, al artista del catálogo si se sabe cuál es y, si no, a sus álbumes guardados. Los recopilatorios se quedan en texto.

En la biblioteca de prueba (780 álbumes) se encuentra el artista en 754: 750 por nombre exacto y 4 contenidos en el nombre. En 26 no.

## 3. Reproducir en el artista

Suena lo que Apple da en la relación `default-playable-content`, que es lo que usa su web: una emisora `ra.a-<id>` de clase `artistOnly`, es decir, canciones solo de ese artista elegidas por Apple. Los 8 artistas comprobados eran iguales. Responde a la duda del usuario: no es la lista de canciones principales, y el orden no se controla.

- Que Música en macOS haga lo mismo es una deducción a partir de su web. No se ha comprobado.
- La relación no está documentada. Si no llega, no hay botón.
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
| `Components/TrackRowView.swift` | Un `NSColor` para `EqualizerIcon` | Lo pide esa vista, que es de `Player/` |
| `Pages/DetailPage.swift`, `Pages/ArtistPage.swift` | `Color(nsColor: .windowBackgroundColor)`, dos usos | SwiftUI tiene ese fondo como estilo, pero no como `Color`, y aquí se mezcla con otro |

Ninguna vista de AppKit. `UIPreview/AccessibilityTree.swift` también usa AppKit, solo en las pruebas.

## Pruebas

- `swift test --no-parallel`: 799 pruebas, todas pasan. Después solo se han tocado el nombre de una medida (13 pruebas de favoritos repetidas) y el ancho de una línea.
- Autotest de páginas (`PRESTO_SELFTEST_ONLY=pages`): «Todo correcto».
- Autotest entero, dos pasadas con la máquina muy cargada (carga 40). No ha salido limpio ninguna de las dos:
  - En la primera, 3 fallos del reproductor por la prueba: contaba las barritas a los 60 ms, cuando las de la fila anterior aún se están fundiendo. Ahora exige que la marca nueva esté ya y que después quede solo esa. En la segunda pasada, bien.
  - Uno distinto en cada pasada, los dos de las letras: «en pausa no se repinta nada» (la primera) y «con la letra a la vista» (la segunda; cambió la canción durante los 20 s que mide). Cada uno pasa en la otra pasada y con las letras solas. Parecen de la carga; la causa no está demostrada. Hay que repetirlo con el Mac tranquilo.
  - Con la app detrás no se prueban atajos ni barra lateral.
- App real con la cuenta, solo lectura: el botón del artista aparece y la página de Canciones pinta su estrella. De las 100 primeras, 99 se preguntaron por el catálogo y 1 por la biblioteca, porque no está en el catálogo; volvieron 3 favoritas en 299 ms y se guardaron. La estrella de un artista favorito no se ha visto con la cuenta real.

Nuevas: `DoubleTapTests`, `FavoriteMarksTests`, `TrackAccessibilityTests`, `FavoriteFeedTests` y casos en `ArtistHeaderTests`, `DisplayMapperTests`, `LibraryPagesTests`, `LivePagePlaybackTests`, `LibraryWriteTests` y `PageRequestTests`.

## Pendiente de medir

Con el Mac tranquilo, comparando `376d412` con esta rama.

| Cambio | Riesgo | Cómo medirlo |
| --- | --- | --- |
| La fila tiene más vistas: estrella, animaciones y accesibilidad | Tiempo por fotograma al desplazar 3.000 canciones | Autotest de UIPreview, «lista de 3000»: mediana, p95 y máximo |
| Lo mismo, dato suelto | En la segunda pasada: mediana 5,6 ms, p95 7,7, máximo 9,0, compilado en depuración y con carga 40. Antes de los cambios salió 1,4 / 1,8 / 6,3 en otras condiciones: no se pueden comparar, pero conviene empezar por aquí | Igual, en Release las dos |
| La duración con palabras se calcula en cada fila aunque nadie la escuche | Igual | Lo mismo, quitando `TrackSpeech.spoken` para comparar |
| `FavoriteMarks` y el registro de filas de `FavoriteFeed` | Memoria con toda la lista recorrida | Memoria del autotest antes y después de recorrerla |
| `loadFavorite` por fila que aparece | Hilo principal; el primero de cada tramo pide las filas de la página | `Metrics`, y una lista de 3.000 en frío |
| Petición de favoritos por tramo | Red y escritura en la base de datos | Intervalo `favorites.fetch` |

## Sin comprobar

- Marcar o desmarcar contra Apple desde esta rama. Un artista no se ha marcado nunca contra Apple: la petición es la misma que para las canciones con otro tipo, probada con un servidor de mentira.
- VoiceOver de verdad: se sabe qué recibe, no cómo suena ni en qué orden ofrece las acciones.
- Con la app delante: clics y teclado reales, foco, tabulador hasta la estrella, y el cristal y los colores con la ventana activa.
- Los ajustes de contraste, transparencia y movimiento, activados.
- Cómo se comporta exactamente Música con el botón del artista.

## Para decidir

- **Tamaño de texto.** ¿Un ajuste propio de tamaño de lista? Es la única forma de tenerlo hoy en macOS.
- **Emisoras de artista «EN DIRECTO».** No lo son; tocarlo es cosa del reproductor.
- **Orden del menú.** Un «Favorito» en la barra de menús daría acceso por teclado sin VoiceOver.

## Cómo deshacerlo

`git revert` del commit de cada punto. El de accesibilidad se apoya en el de favoritos: hay que quitarlo antes. Las estrellas guardadas se quedan en `libraryFavorite` sin estorbar.
