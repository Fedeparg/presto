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
| Cuenta, abajo | Foto o iniciales | No tiene | `/v1/me/social/profile` |

Los nombres en español son los que usa Música («Fijados», «Videoclips», «Hecho para ti»…).

Detalles que no se ven a simple vista:

- Un fijado y su playlist abren la misma página, pero solo se marca la fila pulsada (`SidebarItem`).
- La barra lateral se pinta entera en el primer fotograma con lo guardado (`cachedSidebar`). Lo nuevo se
  pide después del primer contenido y solo si ha caducado: fijados, 2 minutos; favoritas y cuenta, 24 horas.
- Al cambiar de cuenta se olvidan los fijados, la favorita y el nombre.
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

- `swift test`: 789 pruebas en verde (769 antes de empezar).
- Autotest de la barra lateral con datos de mentira (`PRESTO_SELFTEST_ONLY=sidebar`): 11 comprobaciones en verde. Abre las
  secciones nuevas, despliega Fijados, y con el grupo desplegado mete una playlist y quita un fijado sin perder la
  selección.
- Autotest entero, una vez: 109 comprobaciones en verde y 1 fallo, «cada tecla enseña la biblioteca enseguida»
  (17,8 ms de mediana, límite de 16 ms), en Buscar y con la máquina ocupada. No se ha repetido
- App real, con la cuenta en modo solo lectura: Fijados, Videoclips, Hecho para ti y Todas las playlists enseñan sus
  datos, con la favorita en su sitio y la cuenta abajo.

## Sin comprobar

- Las animaciones en movimiento. Se han comprobado el estado final y las capturas, no la fluidez.
- «Reducir movimiento» activado: no se han tocado los ajustes del sistema.
- La foto del perfil: la cuenta usada no tiene, así que solo se ha visto con iniciales.
- El clic real en el triángulo de Fijados: la app de prueba no pudo ponerse delante, así que
  el autotest despliega el grupo cambiando la preferencia. Por lo mismo no se han probado los atajos de teclado
- Una de las tres capturas de Todas las playlists salió con una playlist abierta. Las otras dos, hechas
  después, salieron bien. Lo más probable es un clic del usuario en la ventana, pero no está demostrado.

## Límites conocidos

- **Videoclips no se reproducen.** El motor es solo de audio. Haría falta un reproductor de vídeo (`VideoPlayer`
  de AVKit) con vídeo protegido con FairPlay, y el catálogo solo da la vista previa; o ver si MusicKit
  puede reproducirlos. La tarjeta no se puede pulsar.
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
| Tres peticiones nuevas tras el primer contenido, y la de fijados en cada vuelta de 5 minutos | Red y CPU en reposo | Intervalos `sidebar.detail` |
| `safeAreaBar` con filas pasando por detrás | Desplazamiento de la barra lateral | Fotogramas perdidos al desplazarla |
| Más filas, `DisclosureGroup` y `.animation` en la lista | Navegación | Autotest con `PRESTO_SELFTEST_ONLY=nav` |
| Cuatro páginas nuevas | Memoria tras navegar | Memoria después de abrirlas todas |

## Cómo deshacerlo

Hay un commit por sección, sobre `376d412`. Para quitar una sección basta con borrar su fila en
`SidebarView.swift`. Para quitar solo las animaciones, borrar las dos líneas `.animation(` y la
`.transition(` de ese archivo.
