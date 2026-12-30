# Fase 8: lo destacado del artista y el menú de las canciones

Rama `trabajo/fase-8-artista`, desde `trabajo/fase-8-paginas` (`8449b8d`). Los arreglos de la segunda verificación, que también están aquí, se cuentan en [fase-8-paginas.md](fase-8-paginas.md#tercera-ronda).

| Commit | Qué |
| --- | --- |
| `9b8752d` | Último lanzamiento y canciones más populares, y «…» en las filas |
| `94bd0f3` | Un solo menú, y artista y álbum pulsables en las filas |
| `67d39c8` | Autotest del menú y de los enlaces |
| «Las cabeceras se adaptan…» | Álbum, playlist y artista en una columna estrecha |

## Página de artista

### Qué hace Música

Mirado en la web de Apple Music y en el catálogo público, sin cuenta, con 78 artistas. La app Música no se ha abierto.

- Bajo la cabecera hay un bloque con dos partes: lo destacado a la izquierda y «Canciones más populares» a la derecha, en columnas de 3 que se desplazan en horizontal. Lo tienen 70 de los 78; en otros 8 salen solo las canciones, a todo el ancho.
- Lo destacado es el último lanzamiento en 57 («Nuevo lanzamiento», y en 2 «Próximo lanzamiento») y una elección editorial en 8 (6 playlists y 2 álbumes, vista `featured-release`). En 5 es algo «Fijado por» el artista, que la API pública no da: en 4 de ellos enseñamos el último lanzamiento.
- Son 24 canciones en 67 de 70, y 23 en las otras 3. Debajo de cada una, álbum y año.
- El orden lo da Apple en la vista `top-songs`. No dice cómo lo calcula ni hemos visto nada que indique que lo elija el artista.

### Qué hace Presto

- El mismo bloque (`Pages/ArtistHighlights.swift`). Con la ventana estrecha, lo destacado va encima y las canciones debajo.
- Hasta ahora `latest-release` y `top-songs` ya llegaban, pero se pintaban como dos filas de tarjetas más. Por eso no se reconocía el último lanzamiento.
- **Red.** Ninguna petición nueva. La página pide 24 canciones en vez de 10 (`limit[top-songs]`) y pasa de unos 73–85 KB a 98–112 KB sin comprimir.
- **Controles del sistema.** `ScrollView` con `scrollTargetBehavior`, botones y `Menu`. Sin cristal propio: aquí Música tampoco lo usa.
- **Teclado y VoiceOver.** Las flechas recorren las canciones y la lista sigue al foco. Cada canción es un solo elemento, con sus acciones.
- **Favorito del artista.** Es la estrella al lado del botón grande de reproducir. Con la edición de la biblioteca apagada solo sale si ya es favorito, y no se puede pulsar.

## Cabeceras en una columna estrecha

Con la ventana mínima y la cola o la letra abiertas, a la página le quedan 282 puntos; con la ventana a 900, 422. La cabecera medía por la ventana ancha y se cortaba. Ahora todo sale del ancho de la página (`PageLayout.width`), y lo que cabe se mide en letras, no en puntos: el mismo criterio que `PageLayout` en la rama de búsqueda.

- **Álbum y playlist** (`DetailHeaderLayout`). Si al lado de la carátula no quedan 240 puntos para el texto, va encima, a 140, y el título y el artista bajan de tamaño. Los botones van en una línea; si no caben, en dos; y si ni así, «Reproducir» se queda en su símbolo, con el mismo nombre para VoiceOver.
- **Artista.** El nombre es más pequeño por debajo de 540 puntos y, con el texto grande, encoge antes que salirse de la foto. Si no caben los dos botones con el grande en el centro, se centran los dos. Lo destacado y las canciones van en una sola columna, y el texto del lanzamiento, debajo de su carátula si no cabe al lado.
- **Filas.** Por debajo de 360 puntos no se enseña la duración: dejaba el título en tres letras. VoiceOver la sigue diciendo.

Mirado en una fusión de prueba con la rama de integración, que es la que tiene el panel como columna y el texto ampliable: 760×480 y 900×700 con la cola abierta, al 100 % y al 200 %, en álbum y artista, y una playlist con la letra abierta. Nada se sale por los lados. Al 200 % y 760×480 un título largo deja los botones más abajo, a un desplazamiento.

## Menú de canciones, álbumes y playlists

Está definido una vez (`Components/MenuCommand.swift`) y sale con el clic derecho, con «…», en las tarjetas y en el menú «Canción» de la barra de menús.

### Órdenes, en su orden

| Orden | Inglés | Símbolo | Cuándo no sale |
| --- | --- | --- | --- |
| Reproducir | Play | `play` | No disponible |
| Reproducir a continuación | Play Next | `text.line.first.and.arrowtriangle.forward` | No disponible |
| Añadir a la cola | Add to Queue | `text.line.last.and.arrowtriangle.forward` | No disponible |
| — | | | |
| Añadir a la biblioteca | Add to Library | `plus` | Edición apagada, o ya está |
| Añadir a una playlist ▸ | Add to Playlist | `text.badge.plus` | Edición apagada |
| Añadir a favoritos / Eliminar de favoritos | Favorite / Undo Favorite | `star` / `star.slash` | Edición apagada |
| Cambiar nombre… | Rename… | `pencil` | Todo menos playlists propias |
| — | | | |
| Ir al álbum | Go to Album | `square.stack` | En ese álbum, y en tarjetas de álbum y playlist |
| Ir al artista (▸ si son varios) | Go to Artist | `music.microphone` | En ese artista, y en playlists |
| — | | | |
| Compartir ▸ Copiar enlace, Compartir… | Share ▸ Copy Link, Share… | `square.and.arrow.up`, `link` | Si no está en el catálogo |
| — | | | |
| Eliminar de la playlist | Remove from Playlist | `text.badge.minus` | Fuera de una playlist propia |
| Eliminar de la biblioteca / Eliminar playlist | Delete from Library / Delete Playlist | `trash` | Edición apagada, o no está |

- **Nombres.** Los de Música están en `MusicUI.framework`, dentro de macOS, en los dos idiomas. Los de la cola coinciden con la [guía de Música](https://support.apple.com/es-es/guide/music/musb1e6d1c76/mac). `MusicUI` conserva también «Reproducir al final», más antiguo. «Cambiar nombre…» y «Eliminar playlist» ya eran de Presto.
- **Símbolos.** Están nombrados en el ejecutable de Música todos menos `star.slash`, `text.badge.minus`, `trash` y `pencil`, que son elección nuestra. Que aparezcan ahí no demuestra que sea en esta misma orden.
- **Orden.** Es nuestro, por grupos. El exacto de Música para Mac no se ha podido comprobar: la web sin sesión solo ofrece compartir.

### Lo que Música tiene y aquí no está

No se enseña apagado: no sale.

| Orden | Por qué falta |
| --- | --- |
| Descargar | Presto no reproduce sin conexión |
| Crear emisora | Falta la petición de la emisora de una canción |
| Sugerir menos | Es una valoración negativa: escribe en la cuenta y no está hecha |
| Obtener información, Ver créditos | No existen esas pantallas |
| Fijar y desfijar | No existe todavía en ninguna parte de Presto: la barra lateral enseña lo fijado, pero cambiarlo es escribir en la cuenta y no está hecho |

Tampoco hay selección múltiple: las listas solo eligen una canción.

### De dónde sale adónde ir

- **Catálogo.** El álbum está en la dirección de cada canción. Para los artistas, las páginas de álbum, playlist, artista y búsqueda piden ahora `include[songs]=artists`: entre 1,2 y 2,2 KB más, ya comprimidos, y ninguna petición más.
- **Biblioteca.** De la base de datos local.
- **Canciones que solo están en playlists.** Apple no da su álbum ni su artista: son más de la mitad en la biblioteca con la que se ha mirado. Se preguntan al elegir la orden, con una petición pequeña que se recuerda hasta cerrar la app. Si contesta cuando ya se ha cambiado de página, no se mueve de ella. Si firman varios, va al primero; la vez siguiente ya sale el submenú.
- **Sin catálogo** (subidas por el usuario): solo lo que se sepa.

### En las filas

- «…» sale con el ratón encima o con la fila elegida, en un hueco reservado: la duración no se mueve. Al pasar el ratón se repinta esa fila y ninguna más, y el menú no se prepara hasta que se abre.
- Va fuera del elemento de accesibilidad de la fila. Para VoiceOver la fila sigue siendo un elemento y «…», otro, un botón de menú llamado «Más».
- El artista y el álbum son enlaces solo en la fila señalada o elegida: se subrayan con el ratón encima y no eligen la fila ni la reproducen. VoiceOver los tiene como acciones de la fila.

## Pruebas

- `swift test --no-parallel`: 856 pruebas, todas pasan. Nuevas: `ArtistHighlightsTests`, `LibraryMenuCommandTests`, `MusicLinksTests`, `DetailHeaderLayoutTests` y casos en `PageRequestTests` y `DisplayMapperTests`.
- Autotest de páginas en segundo plano: 74 comprobaciones, ningún fallo. `PRESTO_SELFTEST_ONLY=menu` pasa solo el menú y los enlaces.
- Con la app delante, en oscuro y desde un `.app`: «…» y el clic derecho abren el mismo menú, con símbolo en todas las órdenes, y abrirlo no reproduce, ni elige la fila, ni da ninguna orden. Los clics son sintéticos.

## Sin comprobar

- El menú abierto en claro, y el de una canción no disponible abierto de verdad (lo que ofrece sí se prueba). En esa pasada fallaron tres comprobaciones que dependen de poner el ratón sobre una segunda fila después de cerrar un menú; en segundo plano pasan. Puede ser el ratón de verdad, que estaba sobre la ventana, pero no está demostrado.
- «Copiar enlace» y «Compartir…» no se han pulsado: el primero cambiaría el portapapeles.
- Los menús y los enlaces contra Apple. Las peticiones se han hecho al catálogo público y con un servidor de mentira.
- El botón del artista y su emisora con la cuenta real: la reproducción estaba parada.
- VoiceOver, Control por voz y el acceso total por teclado de verdad. Se sabe qué reciben.
