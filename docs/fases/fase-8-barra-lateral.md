# Fase 8: barra lateral

La barra lateral tiene las secciones de la de Música, en su orden y con sus iconos, y cada sección nueva
tiene ruta y página. Todo es de solo lectura: solo se hacen peticiones GET.

## Qué hay y de dónde sale

| Fila | Icono | Página | Origen |
| --- | --- | --- | --- |
| Fijados | `pin` | Rejilla; la fila se despliega | `/v1/me/library/pins`, en el orden de la respuesta |
| Videoclips | `music.note.tv` | Rejilla apaisada, 16:9 | `/v1/me/library/music-videos`, con la carátula del catálogo |
| Hecho para ti | `person.crop.square` | Rejilla | `/v1/me/library/playlists?filter[featured]=made-for-you` |
| Todas las playlists | `square.grid.3x3` | Rejilla | SQLite; si aún no hay biblioteca local, `/v1/me/library/playlists` |
| Canciones favoritas | `star.square` | La de la playlist | La playlist con la etiqueta `favorited` (`extend[library-playlists]=tags`) |
| Playlists | Miniatura, o `music.note.list` si no hay carátula | La de siempre | SQLite |
| Cuenta, abajo | Foto, iniciales o `person.crop.circle.fill` | Abre los Ajustes de la app (`openSettings`) | `/v1/me/social/profile` |

Los nombres en español son los que usa Música («Fijados», «Videoclips», «Hecho para ti»…).

Detalles que no se ven a simple vista:

- Un fijado y su playlist abren la misma página, pero solo se marca la fila pulsada (`SidebarItem`).
- La barra lateral se pinta entera en el primer fotograma con lo guardado (`cachedSidebar`). Lo nuevo se
  pide después del primer contenido y solo si ha caducado: fijados, 2 minutos; favoritas y cuenta, 24 horas.
  Son tres peticiones. La sincronización da una vuelta cada 5 minutos, así que los fijados se piden en todas.
  La que busca la favorita trae las etiquetas de 100 en 100 playlists: con más de 100 son varias peticiones.
- Si una falla, se espera antes de repetirla: un cuarto de hora, una hora, cuatro… y como mucho lo que tarda en
  caducar ese dato (los fijados, siempre un cuarto de hora). Estar sin conexión o sin sesión no cuenta como fallo.
- Al cambiar de cuenta se olvidan los fijados, la favorita y el nombre.
- La fila de la cuenta está siempre que haya sesión. Si Apple no da el nombre, se lee «Cuenta» y el avatar es un símbolo.
- Si el fijado marcado se quita en otro dispositivo, se marca su playlist. Si era un álbum, un artista o una canción no hay otra
  fila que lo represente, y no queda ninguna marcada mientras siga abierta su página. Una carpeta deja de estar
  marcada en cuanto se cambia de página.
- «Hecho para ti» solo enseña lo que está en la biblioteca. Las mezclas semanales que no se han añadido
  siguen en Inicio.

## Componentes del sistema

Usados: `List` con `.listStyle(.sidebar)`, `Section`, `DisclosureGroup`, `Label`, SF Symbols,
`safeAreaBar(edge: .bottom)` para la cuenta (con `scrollEdgeEffectStyle(.hard)`: con el borde suave se leía la fila de detrás), `@AppStorage` para
recordar si Fijados está desplegado y `PersonNameComponents` para las iniciales.

Propios:

- El círculo con las iniciales: SwiftUI no tiene un avatar. Es un `Text` sobre un `Color.gradient`.
- Las miniaturas y las tarjetas son `ArtworkView` y `MediaCardView`, que ya existían.

### AppKit que queda en mi pieza

| Dónde | Usos | Motivo |
| --- | --- | --- |
| Barra lateral y páginas nuevas | 0 | Todo es SwiftUI |
| `UIPreview/SidebarSelfTest.swift` | 1 archivo | Es una prueba: lee la `NSTableView` que `List` crea por debajo. No va en la app |

## Accesibilidad

La barra lateral es una `List` normal: por debajo es un `NSOutlineView`, y de ahí vienen el teclado, la
jerarquía y el estado de los grupos.

| Qué | Cómo queda |
| --- | --- |
| Filas | Un solo elemento con su nombre. Iconos y miniaturas son decorativos y no se leen |
| «Biblioteca» y «Playlists» | Cabeceras. El sistema también daba por cabecera Fijados y las carpetas; se les ha quitado |
| Fijados y carpetas | Flecha derecha despliega, izquierda pliega, y el sistema anuncia el estado. Las carpetas ahora se pueden marcar: antes las flechas se las saltaban |
| Teclear en la lista | Salta a la fila que empieza así (del sistema) |
| Cuenta | Botón. La etiqueta es el nombre, que es lo que se ve (Control por voz), y la pista dice que abre los Ajustes |
| Tarjetas | Un botón con título y autor. Pulsarlo abre; «Reproducir» es una acción suya |
| Videoclips | Un elemento con título y artista, sin papel de botón porque no se pueden pulsar |
| Botón de reproducir de la tarjeta | Sale también con el foco del teclado, y se llega a él con el tabulador |
| Tamaño de la barra lateral (Ajustes del Sistema) | La lista cambia texto, símbolos y filas. Las miniaturas la siguen: 18, 22 o 26 puntos; el avatar, 6 más |
| Texto | Estilos del sistema (`.body`, `.callout`). La tarjeta crece si el texto crece. Las iniciales van a la medida del círculo |
| «Reducir transparencia» | Material y cristal son los del sistema |
| «Aumentar contraste» | El círculo de las iniciales se oscurece; lo demás son colores semánticos |
| «Diferenciar sin color» | Nada depende solo del color: la fila elegida tiene fondo y negrita |

**Tamaño de texto.** En este macOS (27.3.1), los estilos de texto de SwiftUI no crecen con `dynamicTypeSize`:
`.callout` y `@ScaledMetric` miden lo mismo en `.large` y en `.accessibility3`. No se ha visto qué hace el ajuste de tamaño de
texto de Ajustes del Sistema. Si el sistema los agranda, las tarjetas de las rejillas crecen, pero las filas
horizontales de Inicio tienen el alto fijo (`ShelfView`) y habría que cambiarlas.

**Comprobado** leyendo el árbol de accesibilidad de la propia app, en segundo plano: cabeceras, un elemento por
fila, botón de la cuenta, tarjetas con su acción, videoclips, flechas en Fijados y en una carpeta, y teclear para
saltar.

**Sin comprobar:** VoiceOver de viva voz, Control por voz y Control por botón; el foco del teclado en las
tarjetas y su botón de reproducir (hace falta la app delante); y los ajustes de contraste, transparencia y tamaño de barra
lateral activados de verdad.

## Qué anima cada cosa

| Qué | Animación | Con «Reducir movimiento» |
| --- | --- | --- |
| Desplegar y plegar Fijados y las carpetas | La de `DisclosureGroup` en `List` | La decide el sistema |
| Cambio de selección | La de `List` | La decide el sistema |
| Playlists y fijados que llegan, se van o cambian de sitio | `.animation(.smooth)` sobre las filas de `List` | Sin animación |
| La cuenta, la primera vez que se sabe | Fundido (`.transition(.opacity)`) | El mismo fundido |
| Tarjetas de las rejillas nuevas al pasar el ratón | Lo mismo que el resto de tarjetas: aparece el botón de reproducir, hoy sin animación | Igual |

Al abrir la app no se anima nada: lo guardado ya está puesto. En reposo no hay trabajo por fotograma. Animar el
botón de las tarjetas afecta a toda la app, así que no se ha cambiado solo aquí. Los videoclips no lo
enseñan porque no se pueden reproducir.

## Comprobado

- `swift test`: 801 pruebas en verde (769 antes de empezar).
- Autotest entero, en segundo plano y con datos de mentira: 128 comprobaciones en Debug y 119 en Release, sin
  fallos. Las nueve de diferencia, «en pausa» entre ellas, solo existen en Debug, porque `BodyCount.isEnabled` es
  falso en Release.
- «En pausa», en la letra, falla unas veces sí y otras no: una pasada anterior, en Debug, dio 125 correctas y ese
  fallo. También pasa en la base (2 de 5), así que no es de esta rama.
- La parte de la barra lateral (`PRESTO_SELFTEST_ONLY=sidebar`) cubre las secciones nuevas, los fijados, los cambios
  con el grupo desplegado, el teclado, el árbol de accesibilidad y la cuenta, con y sin nombre.
- App real, con la cuenta en modo solo lectura y antes de los cambios de accesibilidad: Fijados, Videoclips, Hecho para ti y Todas las playlists enseñan sus
  datos, con la favorita en su sitio y la cuenta abajo.

## Cambios tras la verificación

| Qué pasaba | Cómo queda |
| --- | --- |
| Al quitarse en otro dispositivo el fijado marcado, ninguna fila quedaba marcada | Si es una playlist, se marca la suya. Un álbum o un artista no tienen otra fila |
| Una carpeta seguía marcada al abrir otra página o volver atrás en la misma sección | Se desmarca con cualquier cambio de página |
| Sin nombre en el perfil no había fila, y un fallo se repetía en cada vuelta | Fila «Cuenta» y espera creciente |
| La cuenta abría la web de Apple | Abre los Ajustes de la app. Decisión del usuario: pantalla propia, solo con lo que Presto puede cambiar |
| Se podían quitar varias conexiones sin que fallara ninguna prueba | Cada una tiene la suya: el aviso de cada vuelta, el olvido al cambiar de cuenta (de punta a punta), los parámetros de las cuatro peticiones y la favorita recién creada |

Se han hecho 21 roturas a propósito y todas las detecta alguna prueba. No se han roto la escala de la espera, el perfil sin
nombre ni las comprobaciones del autotest.

## Sin comprobar

- Las animaciones en movimiento. Se han comprobado el estado final y las capturas, no la fluidez.
- «Reducir movimiento» activado: no se han tocado los ajustes del sistema.
- La foto del perfil: la cuenta usada no tiene, así que solo se ha visto con iniciales.
- El clic real en el triángulo de Fijados y los atajos de teclado: las pruebas van en segundo plano y eso necesita la
  app delante (`PRESTO_SELFTEST_FRONT=1`). El triángulo sí se ha probado con las flechas y con la preferencia.
- La ventana de Ajustes: la escena no está en esta rama, se añade en `PrestoScene.swift` al fusionar. Hasta entonces, pulsar la
  cuenta no abre nada. Lo comprobado, con un doble, es que al pulsar la fila se pide abrirla.
- La app real tras los cambios de la verificación: no se ha abierto.
- Una de las tres capturas de Todas las playlists salió con una playlist abierta. Las otras dos, hechas
  después, salieron bien. Lo más probable es un clic del usuario en la ventana, pero no está demostrado.

## Límites conocidos

- **Videoclips no se reproducen.** El motor es solo de audio. Haría falta un reproductor de vídeo (`VideoPlayer`
  de AVKit) con vídeo protegido con FairPlay, y el catálogo solo da la vista previa; o ver si MusicKit
  puede reproducirlos. La tarjeta no se puede pulsar.
- **Las carpetas no tienen página.** En Música enseñan lo que hay dentro. Aquí marcarlas deja la página que hubiera.
- **Fijar y desfijar** no está: es escritura.
- Apple dice por cada fijado si pulsarlo abre, reproduce o reproduce en aleatorio. Se ignora: en la barra
  lateral siempre se abre.
- Algunas playlists (4 de 30 en la cuenta usada) tienen una carátula con dirección firmada que caduca. Si
  caduca y no está en la caché de disco, la miniatura queda como un cuadro de color.
- Si los fijados cambian con el grupo desplegado, AppKit puede escribir en el registro «reentrant operation in
  its NSTableView delegate». No se ha visto ningún efecto en pantalla.

## Pendiente de medir

Nada de esto tiene cifras válidas: la máquina estaba ocupada. Comparar con `376d412`, alternando las dos
versiones, con `PRESTO_MEASURE_DRY=1 Scripts/measure.sh`.

| Cambio | Puede afectar a | Cómo medirlo |
| --- | --- | --- |
| `cachedSidebar` lee SQLite y la caché antes del primer fotograma, y el árbol de playlists se lee dos veces (aquí y al suscribirse) | Arranque | Tiempo hasta el primer contenido |
| Una miniatura por playlist visible | Arranque y memoria | Primer contenido, y memoria en Inicio con todas las miniaturas a la vista |
| Tres peticiones nuevas tras el primer contenido si lo guardado ha caducado, y la de fijados en cada vuelta de 5 minutos | Red y CPU en reposo | Intervalos `sidebar.detail` |
| `safeAreaBar` con filas pasando por detrás | Desplazamiento de la barra lateral | Fotogramas perdidos al desplazarla |
| Más filas, `DisclosureGroup` y `.animation` en la lista | Navegación | Autotest con `PRESTO_SELFTEST_ONLY=nav` |
| Un `@FocusState` por tarjeta que se puede reproducir | Desplazamiento de las rejillas | Autotest, «scroll, rejilla de 800», contra `64ed600` |
| Cuatro páginas nuevas | Memoria tras navegar | Memoria después de abrirlas todas |

## Cómo deshacerlo

Hay un commit por sección, sobre `376d412`. Para quitar una sección basta con borrar su fila en
`SidebarView.swift`. Para quitar solo las animaciones, borrar las dos líneas `.animation(` y la
`.transition(` de ese archivo.
