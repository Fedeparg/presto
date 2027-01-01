# Fase 10 — Los menús, como los de Música

Rama `trabajo/fase-10-menus`, sobre `2614b9e`. Los menús del clic derecho, los de los botones «…» y la barra de menús llevan las opciones de Música en su orden, con sus separadores, sus nombres y sus iconos.

La referencia del clic derecho son **tres capturas** de Música en inglés: un álbum que está en la biblioteca, una playlist del catálogo que no está y una emisora. De una canción, un artista, un videoclip, una carpeta, la cola y varias canciones elegidas no hay captura: su orden es **deducido**, con los mismos grupos y con el menú «Song» de la barra. De la barra hay captura de cada menú (apartado 3).

## 1. El orden

Está en un solo sitio, `MenuKind.order` (`PrestoUI/Components/MenuOrder.swift`). Cada menú dice qué ofrece, sin orden; `MenuKind.arranged` lo pone en su sitio y quita los grupos vacíos, así que no quedan separadores sueltos.

| Grupo | De Música (capturas) | De Presto, y por qué ahí |
| --- | --- | --- |
| 1. Fijar | Pin Album | Mover un fijado arriba o abajo: es de lo fijado |
| 2. Guardar y ordenar | Add to Library, Add to Playlist ▸ | Cambiar nombre, nueva carpeta dentro, trasladar a carpeta ▸, subir y bajar en una playlist o en la cola: cambian cómo está guardado |
| 3. Reproducir (con icono) | Play, Shuffle, Play Next | Añadir a la cola, junto a su pareja; crear emisora, que se pone a sonar |
| 4. Gusto | Favorite, Suggest Less | — |
| 5. Información | — | Get Info, en un grupo suyo antes de los «Show…», como en el menú «Song» |
| 6. Ver | Go to Artist, Show Album in Library, Show in Apple Music | Ir al álbum, delante del artista. En una canción, además, Show Artist in Library y Show in Playlist ▸, que están en el menú «Song» |
| 7. Compartir (con icono) | Share Album… ▸, Share Playlist… ▸, Share Station… ▸ | Canción, artista y videoclip: el nombre es deducido |
| 8. Quitar | Delete from Library | Eliminar de la playlist, de la cola, la playlist o la carpeta |

**Iconos.** Solo en los grupos 3 y 7. «Añadir a la cola» y «Crear emisora» lo llevan porque en las capturas lo lleva todo su grupo.

## 2. Música y Presto

`|` es un separador, `▸` un submenú e (i) un icono. En cursiva, lo que es de Presto.

| | Música | Presto |
| --- | --- | --- |
| Álbum en la biblioteca | Pin Album \| Download, Add to Playlist ▸ \| (i) Play, (i) Shuffle, (i) Play Next \| Favorite, Suggest Less \| Go to Artist, Show Album in Library, Show in Apple Music, Show in iTunes Store \| (i) Share Album… ▸ \| Delete from Library | Pin Album \| Add to Playlist ▸ \| (i) Play, (i) Shuffle, (i) Play Next, *(i) Add to Queue* \| Favorite, Suggest Less \| *Get Info* \| Go to Artist, Show Album in Library, Show in Apple Music \| (i) Share Album… ▸ \| Delete from Library |
| Playlist del catálogo | Add to Library, Add to Playlist ▸ \| (i) Play, (i) Shuffle, (i) Play Next \| Favorite, Suggest Less \| (i) Share Playlist… ▸ | Add to Library, Add to Playlist ▸ \| (i) Play, (i) Shuffle, (i) Play Next, *(i) Add to Queue* \| Favorite, Suggest Less \| *Get Info* \| (i) Share Playlist… ▸ |
| Emisora | (i) Play \| (i) Share Station… ▸ | Igual. Antes no tenía menú |

Deducidos, con todo lo que pueden llevar:

| | Presto |
| --- | --- |
| Álbum fuera de la biblioteca | Add to Library, Add to Playlist ▸ \| (i) Play, (i) Shuffle, (i) Play Next, (i) Add to Queue \| Favorite, Suggest Less \| Get Info \| Go to Artist \| (i) Share Album… ▸ |
| Playlist propia | Pin Playlist \| Add to Playlist ▸, Rename…, Move to Folder ▸ \| (i) Play, (i) Shuffle, (i) Play Next, (i) Add to Queue \| Favorite \| Get Info \| (i) Share Playlist… ▸ \| Delete Playlist |
| Canción | Pin Song \| Add to Library, Add to Playlist ▸, Move Up, Move Down \| (i) Play, (i) Play Next, (i) Add to Queue, (i) Create Station \| Favorite, Suggest Less \| Get Info \| Go to Album, Go to Artist, Show Artist in Library, Show Album in Library, Show in Apple Music, Show in Playlist ▸ \| (i) Share Song… ▸ \| Remove from Playlist, Delete from Library |
| Artista | Pin Artist \| (i) Create Station \| Favorite \| Go to Artist, Show in Apple Music \| (i) Share Artist… ▸ |
| Videoclip | Add to Library, Add to Playlist ▸ \| (i) Play \| Get Info \| Go to Artist \| (i) Share Music Video… ▸ \| Delete from Library |
| Varias canciones | Add to Library, Add to Playlist ▸, Move Up, Move Down \| (i) Play, (i) Play Next, (i) Add to Queue \| Favorite, Undo Favorite, Suggest Less, Undo Suggest Less \| Remove from Playlist, Delete from Library |
| Carpeta | Rename…, New Folder Inside…, Move to Folder ▸ \| Delete Folder |
| Entrada de la cola | Move Up, Move Down \| (i) Play \| Remove from Queue |

Es el mismo contenido (`LibraryMenuItems`) en la tarjeta, la fila, la cabecera, la barra de herramientas, la barra lateral, la cápsula, el buscador y «Archivo › Elemento de la barra lateral». El minirreproductor sigue enseñando solo lo que se hace sin abrir una página.

## 3. La barra de menús

El contenido de cada menú está en `Support/MenuBar.swift`, y el de «Canción», en `Components/SongBar.swift`, porque su orden y sus iconos no son los del clic derecho. En cursiva, lo de Presto; lo que falta de Música, en el apartado 5.

| Menú | Presto |
| --- | --- |
| File | New ▸ (Playlist… ⌘N, Playlist from Selection… ⇧⌘N, Playlist Folder…) \| Close ⌘W \| *Sidebar Item ▸* |
| View | Sort By ▸ \| (i) Find ⌥⌘F \| Show Playing Next ⌥⌘U, Show Lyrics ⌃⌘U \| *barra lateral ⌃⌘S* \| *traducción y pronunciación de la letra* \| *tamaño del texto* \| *panel de rendimiento ⇧⌘D* \| Enter Full Screen |
| Song | Add to Playlist ▸ \| (i) Share ▸ \| Play Next, Add to Queue, Create Station \| Get Info… ⌘I \| (i) Show Artist in Library, (i) Show Album in Library, (i) Show in Apple Music, (i) Show in Playlist ▸ \| Remove from Playlist, Delete from Library \| *Current Song ▸* |
| Controls | Play ␣, Stop ⌘., Next Track ⌘→, Previous Track ⌘←, Go to Current Song ⌘L \| volumen: *⌘↑*, *⌘↓*, ⇧⌘↑, ⇧⌘↓ \| (i) Shuffle ▸, (i) Repeat ▸ \| Back ⌘[ \| *avanzar y retroceder 10 segundos* |
| Account | Account Settings…, Sign Out… |
| *Go* | *Forward ⌘], Reload ⌘R, Search ⌘F* \| *las secciones* |
| Window | lo del sistema \| (i) Presto ⌘0, (i) MiniPlayer ⌥⌘M \| Switch to MiniPlayer ⇧⌘M, Now Playing ⇧⌘F \| *Keep MiniPlayer on Top* \| Bring All to Front |
| Help | (i) Presto Help ⌘? \| Keyboard Shortcuts |

- **Canción.** Las de Música están siempre, y apagadas si no se pueden dar: sin nada elegido, todas. Las que solo tiene Presto o solo valen a veces (reproducir, añadir a la biblioteca, favorita, sugerir menos, fijar, mover, ir al álbum, ir al artista) salen cuando sirven para lo elegido.
- **Mostrar en playlist** usa las listas que ya están en el Mac: una playlist que no se ha abierto ni descargado no sale.
- **Detener** para y vuelve al principio de la canción. La cola se queda entera, también lo añadido a mano, y al reproducir sigue por ahí. Una tarjeta que se estuviera cargando ya no suena. Una emisora solo se calla.
- **⌘.** es también cancelar en todo macOS: con una hoja, una alerta, una pregunta o una ventana emergente delante la cierra, también con la ventana principal cerrada, y escribiendo en un campo hace lo que Escape. Solo detiene si no hay nada que cancelar (`PlayerKeyGuard`).
- **⌘N y ⇧⌘N** se apagan con una hoja o una pregunta delante: la suya no podría salir.
- **Cerrar sesión** abre los Ajustes de Presto y pregunta allí, que es donde se explica qué se borra. En el menú no salen ni el nombre ni el correo.
- **«Atrás» y «Buscar» en la página** han salido de «Ir», que es solo de Presto: ahora están donde Música.
- **«Genius Shuffle»** es aquí «Mezcla de tu biblioteca», detrás de «Previous Track» y con su mismo atajo, ⌥Espacio ([fase-10-mezcla.md](fase-10-mezcla.md)).
- **Ayuda** abre en el navegador el README y [ATAJOS.md](../ATAJOS.md) ([SHORTCUTS.md](../SHORTCUTS.md) en inglés). El repositorio es público: los ve cualquiera.

**Atajos.** Ninguno de los que había cambia de tecla. Son nuevos ⌘N, ⌘. y ⌘?. ⌘↑ y ⌘↓ para el volumen son de Presto.

**Lo que no se puede imitar.** SwiftUI pone los menús propios detrás de «View», así que «Song» no puede ir antes, como en Música. Y entre «New» y «Close» deja un separador que Música no tiene: con «New» en el grupo de «Close», el separador sube al principio del menú. Quitarlo obligaría a rehacer a mano el «Close» del sistema.

## 4. Lo nuevo

| Qué | Cómo |
| --- | --- |
| Aleatorio en un álbum o una playlist | `PageSource.shuffle(_:)`. Si faltan canciones, espera a tenerlas todas y mientras enseña la tarjeta cargando |
| Mostrar álbum en la biblioteca | Abre el álbum de la biblioteca. En una canción, el suyo |
| Mostrar en Apple Music | Abre en Presto la página del catálogo. No abre la app Música |
| Añadir a una playlist, para una playlist entera y para un álbum sin abrir | Se piden antes todas las canciones, y mientras llegan se ve un aviso de que se está en ello. Si no llegan, no se añade ninguna y se dice. Se mandan de cien en cien y en orden: si una tanda falla no se manda ninguna más, y se dice cuántas han entrado de cuántas. Las que no se pueden añadir no cuentan |
| Sugerir menos en álbumes y playlists | Solo si están en el catálogo, como en las canciones; puesto, sale «Deshacer Sugerir menos». Va por las valoraciones, que Apple documenta para los dos ([álbum](https://developer.apple.com/documentation/applemusicapi/add-a-personal-content-rating-4zesn), [playlist](https://developer.apple.com/documentation/applemusicapi/add-a-personal-content-rating-76n4r)). **Sin probar con una cuenta** |
| Menú de las emisoras | Reproducir y compartir |
| «Compartir álbum…» y los demás | Antes decía «Compartir» a secas |

**Cuándo salen los dos «Mostrar».** Solo si está en la biblioteca: en la captura de la playlist que no está no sale ninguno. No se ofrece ir a la página en la que ya se está, ni repetir a dónde lleva «Ir al álbum». Se sabe sin red.

**Arrastrar no cambia.** El menú ya deja meter una playlist en otra, pero soltarla encima en la barra lateral sigue sin hacerlo: al ordenar sería fácil meter cientos de canciones sin querer.

## 5. Lo que falta de Música

| Opción | Por qué no está |
| --- | --- |
| Download | MusicKit no lo permite a otras apps ([../DESCARGAS.md](../DESCARGAS.md)) |
| Show in iTunes Store | Abriría otra tienda |
| File: Open Stream URL, Library, Import, Burn, Show in Finder, Convert, Page Setup, Print | Son de archivos propios y de imprimir, que Presto no tiene |
| Song: película, programa de TV, descargar | No están en Presto |
| View: View Options, Status Bar | No hay columnas que elegir ni barra de estado |
| Account: familia, notificaciones, privacidad, autorizaciones, canjear, lista de deseos, compras, descargas | Son de la tienda y de la cuenta de Apple |
| Help: Apple Service and Support | Es la asistencia de Apple, que no atiende a Presto |
| Window: Equalizer, Activity, Visualizer | No existen en Presto |

## 6. Accesibilidad

- Las acciones de VoiceOver salen de la misma lista y en el mismo orden, sin separadores. Las que se ofrecen con VoiceOver apagado están escritas a mano, por no ordenar una lista en cada fila que aparece; una prueba vigila que sigan el orden.
- **SwiftUI da las acciones al sistema al revés de como se escriben** (visto en macOS 27.3, leyendo lo que recibe la accesibilidad del sistema). Por eso en el código van de la última a la primera. Antes salían del revés: «Eliminar de la playlist» era la primera.
- Los diálogos que piden un nombre empiezan con el cursor en él, también con «Navegación con teclado» encendida, que le daba el foco a un botón. El campo se busca con AppKit: `@FocusState` no llega a los de una alerta.
- ⌘I sigue en «Canción»; con varias elegidas sale apagada, en su grupo.

## 7. Pruebas

`MenuOrderTests` fija la lista exacta, con sus separadores, de cada tipo de elemento, y monta el menú del sistema para mirar separadores, iconos y submenús. `MenuBarTests` hace lo mismo con cada menú de la barra, con y sin selección. `MusicLinksTests`, `LivePagePlaybackTests` y `LibraryEditingPageTests` cubren las páginas de la biblioteca y del catálogo, el aleatorio y añadir una playlist o un álbum enteros.

- `swift test` entero: 2337 pruebas sin fallos, de las que 13 se saltan: piden red o datos de una cuenta.
- Autotest, en segundo plano y sin fallos: `menubar`, `menu`, `selection`, `mini`, `info`, `pages`, `drag`, `sidebar`, `search` y `player`. `menubar` mira además que en la barra real no haya atajos repetidos ni separadores sueltos, que al pedir un nombre se empiece escribiéndolo y que ⌘. cierre la pregunta y «Obtener información» sin tocar la música. Con la app detrás, los menús que dependen de la ventana activa están apagados: que ⌘. detiene y que ⌘N se apaga con una hoja delante lo cubren las pruebas, no el autotest. `settings`, `artists` y `lyrics` se pasaron antes de los últimos arreglos.

## 8. Sin comprobar

- El orden de lo que no tiene captura.
- Los textos en español frente a los de Música: las capturas están en inglés. «Mostrar álbum en la biblioteca», «Mostrar en Apple Music» y los «Compartir …» son traducción nuestra.
- Los submenús de Música: en las capturas están cerrados. Los de Presto se quedan como estaban, con sus iconos.
- «Sugerir menos» sí se ha probado con una cuenta: la parte `sugerir-menos` de la sonda lo puso y lo quitó en una canción, un álbum y una playlist, y todo quedó como estaba. Falta hacerlo desde el menú.
- Lo demás no se ha probado con una cuenta. Que la dirección `music.apple.com/{país}/station/{id}` abre la emisora se ha visto con una pública (Apple Music 1), no con una personal.
- El menú de la app real, con los ojos y con VoiceOver.
- «Enter Full Screen»: la pone macOS al final de «View» y en segundo plano no sale.
- Pulsar los atajos nuevos con la ventana delante: el autotest los manda con la app detrás, también ⌘. con un diálogo abierto.
- Detener con música de verdad: solo se ha probado con el motor de las pruebas.
- Las páginas de ayuda en el navegador.
