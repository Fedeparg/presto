# Fase 9: Inicio, Buscar, artista y Artistas de la biblioteca

Rama `trabajo/fase-9-portada`, desde `556b929`. Arregla lo que la revisión de diseño, accesibilidad y estados encontró en esas cuatro páginas, y pone Artistas en dos columnas, como en Música.

**Estado:** hecho y probado con datos de mentira. No se ha abierto la app real ni tocado ninguna cuenta. Lo que eso deja sin comprobar está [al final](#sin-comprobar).

## Qué cambia para quien la usa

| Antes | Ahora |
| --- | --- |
| Artistas era una rejilla de círculos: para ver a otro había que volver y buscar por dónde se iba | La lista a la izquierda y, a la derecha, los álbumes del elegido con sus canciones |
| La página de un artista de la biblioteca solo enseñaba carátulas | Sus álbumes con sus canciones, reproducir, aleatorio, favorito, «…» y cuánto hay |
| En Buscar, el título iba debajo del campo y desaparecía al escribir | Está arriba, donde en las demás páginas, y no se mueve |
| Las categorías parecían álbumes y no decían qué eran | Fichas apaisadas con el nombre dentro, bajo «Explorar categorías», el encabezado que manda Apple |
| Los mejores resultados ocupaban media ventana | Fichas de 64 puntos, hasta tres por fila: las canciones se ven sin bajar |
| «Ver todo» era un texto suelto a la derecha | El propio encabezado lleva a la lista entera, con su flecha |
| Lo encontrado en la biblioteca se quedaba viejo si algo cambiaba | Se vuelve a buscar si cambia, y al volver a la página |
| Si el catálogo fallaba con resultados en pantalla, no se decía | Lo dice abajo, sin taparlos, con «Reintentar» |
| En un artista, la foto era baja y a la izquierda de «Reproducir» había un hueco | Foto más alta y tres botones: «…», «Reproducir» y la estrella |
| Las tarjetas grandes no decían de qué eran y fundían la carátula desde el 60 % | Dicen «Hecho para ti», «Emisora» o lo que mande Apple, y se funden solo al final, desde el 82 % |

## Artistas en dos columnas

A la izquierda, «Todos los artistas» y cada uno con su foto de 36 puntos. A la derecha, lo del elegido, o la rejilla de todos los álbumes si es «Todos».

- **Teclado.** Flechas, Inicio, Fin, escribir las primeras letras (sin mirar acentos ni mayúsculas, con un segundo entre letra y letra) e Intro, que reproduce todo lo suyo. El doble clic hace lo mismo. El espacio sigue siendo la pausa, así que no cuenta como letra.
- **El sitio.** Mientras vive la ventana se recuerda a quién se eligió, por dónde iba la lista y por dónde iba cada uno de los últimos doce. No se guarda entre arranques.
- **Si el elegido desaparece** de la biblioteca, se pasa al que ocupa su lugar.
- **Ancho.** La lista mide 300, 240 o 204 puntos según lo que quede para la página, a saltos: así abrir un panel no la recoloca en cada fotograma. Con menos de 500 (la ventana mínima con un panel) no caben las dos y sigue la rejilla.
- **Qué canciones salen.** De un disco suyo, todas, también en las que solo toca otro. De un recopilatorio, las suyas. Las que Apple da sin álbum van juntas al final, en «Otras canciones», que no se cuenta como álbum en el resumen.
- **⌘A, Escape, los menús y el panel de información** trabajan con las canciones del elegido.

| Pieza | Dónde |
| --- | --- |
| Quién está elegido, su página y el sitio | `Pages/LibraryArtistsModel.swift` |
| Las dos columnas y la lista | `Pages/LibraryArtistsPage.swift` |
| Lo de un artista | `Pages/LibraryArtistPage.swift` |
| De SQLite a la página | `LibraryMapper.artist` |

### Por qué la lista no es una `List`

La primera versión lo era. Falla de dos maneras, medidas en macOS 27.3.1 con 301 filas:

| Cómo se crea | Qué pasa |
| --- | --- |
| Todas las filas de una vez | La tabla avisa siempre: «Application performed a reentrant operation in its NSTableView delegate. This warning will become an assert in the future» |
| 150 filas y el resto después | No avisa, pero la app se cierra (`TableViewListCore_Mac2.swift:5633`) si la lista se quita mientras se abre un panel lateral. En las cinco pruebas, las cinco veces |

Ninguna de las dos depende de Presto: salen igual en un programa suelto con una `List` de textos. El aviso, a partir de 201 filas; con 200, no.

Así que es un `LazyVStack` como el de las listas de canciones, con el teclado y el papel de cada fila puestos a mano. `PRESTO_SELFTEST_ONLY=artists` repite el camino que cerraba la app.

The queue is still a `List`, for reordering and dropping, and since 0.2 it is also filled in steps: at most 190 rows first, then the rest of what comes next, then the rest of what has played (both at once give the warning too). If one of the two is already whole, a single step adds the other. Its list is emptied before it is taken away (`QueueMount`), so the crash above does not reach it. `PRESTO_SELFTEST_ONLY=queue-long` opens, changes and removes long queues.

## Componentes del sistema

`backgroundExtensionEffect` para el color de la foto bajo la barra lateral, `ViewThatFits`, `ScrollPosition`, `onKeyPress`, `Menu`, `contextMenu`, `help` y `Glass`. No hay animaciones nuevas ni excepciones de AppKit nuevas: el gris del artista elegido cuando la lista no tiene el teclado es `.quaternary`, de SwiftUI.

No se usa `.searchable`: la [auditoría de la fase 8](fase-8-auditoria.md) ya lo descartó.

## Cifras

| | Antes | Ahora |
| --- | --- | --- |
| Foto de un artista, en la ventana de referencia | 392 puntos | 520, sin pasar del 63 % del alto de la ventana |
| Botón «Reproducir» del artista | 52 puntos | 72 |
| Tarjeta grande más estrecha | 160 puntos | 200 |
| Separación entre tarjetas | 18 | 20 |
| Estrella de favorito sobre blanco | 1,5:1 | 3,9:1; con «Aumentar contraste», el color del texto |
| Zona que se pulsa en la estrella | 16 puntos | 20 de ancho, sin mover nada |
| Título de una tarjeta grande sobre su color | el que saliera | 5,5:1 como mínimo; 7:1 con «Aumentar contraste» |
| Antetítulo y subtítulo, que van al 85 % | el que saliera | 4,5:1 como mínimo; 7:1 con «Aumentar contraste», que los pone opacos |

Del autotest en Release, en segundo plano:

| | |
| --- | --- |
| Una flecha en Artistas: elegir, colocar y pintar | mediana de 17 a 18 ms, máximo 22 |
| Filas repintadas por flecha | 3: la que se deja, la nueva y la que entra |
| Artistas, quieta y sonando | ningún repintado en 1,5 s |
| Inicio, en pausa y con las carátulas quietas | 1,8 millones de instrucciones por segundo |
| Memoria con la página de un artista | 138 a 140 MB (121 antes): es el color bajo la barra lateral |

Leer de SQLite un artista con 18 álbumes y 200 canciones: 10 ms en Debug (2,4 cuando solo eran carátulas). Se lee una vez y queda en memoria.

## Accesibilidad

| Dónde | Qué cambia |
| --- | --- |
| VoiceOver, Buscar | Dice cuántos resultados han llegado, o que el catálogo ha fallado, una vez |
| VoiceOver, Artistas | Cada fila dice su nombre, si está elegida y si es favorita, y ofrece «Reproducir». Las flechas dicen a quién se llega |
| VoiceOver, un artista | Los títulos de los álbumes son encabezados: se salta de uno a otro |
| VoiceOver, tarjetas | Las que suenan al pulsarlas lo dicen |
| Teclado, Buscar | Las capas tapadas están desactivadas: el tabulador se metía en la que no se ve |
| Teclado, artista | La carátula del último lanzamiento ya no es una parada repetida |
| Texto ampliado | Las tarjetas parten el título y el subtítulo antes de cortarlos, su hueco crece, y al parar el ratón salen enteros. Las filas de Artistas también crecen |
| Contraste | El velo de las tarjetas mide lo que mide el texto y se oscurece con «Aumentar contraste» |

**En claro, una foto oscura baja el contraste de la barra lateral** en la página de un artista: el sistema extiende su color por debajo. Es lo que hace Música.

## Arreglos tras la verificación independiente

| Qué pasaba | Cómo queda | Commit |
| --- | --- | --- |
| Artistas adelantaba hasta 120 fotos al tamaño de la rejilla, que la lista no enseña | Adelanta las de 36 puntos; en una columna, las de la rejilla | `5a8da9e` |
| Con 2 álbumes y una canción suelta, el resumen decía «3 álbumes» | Solo cuenta los álbumes. Con solo canciones sueltas, dice cuántas son | `f7dc353` |
| Si Apple contestaba sin el artista, la página salía sin nombre y con «0 álbumes» | El aviso «Este contenido ya no está disponible» | `d39faa1` |
| Ninguna prueba veía si la ventana dejaba de olvidar al artista elegido con otra cuenta | La hay | `68186d9` |
| Ni si Buscar dejaba de renovar lo encontrado en la biblioteca | La hay, con la página a la vista y al volver a ella | `4e61cad` |
| Ni si las capas tapadas de Buscar dejaban de estar desactivadas | La hay, y las dos usan el mismo `SearchLayer` | `5319c6b` |
| El antetítulo de las tarjetas grandes bajaba hasta 3,8:1 y el subtítulo hasta 4,2:1, según el color | 4,5:1 en los dos. El fondo sale algo más oscuro en los colores saturados | `313ce07` |
| El gris del artista elegido era un color de AppKit sin declarar | Es de SwiftUI, igual a la vista que el de la barra lateral | `27a5e31` |

Se ha quitado cada arreglo y su prueba falla sin él. Los contrastes están calculados con la fórmula de las WCAG sobre todo el espectro, no medidos en la pantalla.

## Al fusionar

Mirado con `git merge-tree` contra las ramas de esta noche, sin tocarlas:

- **`trabajo/fase-9-paginas`:** choca en `SelectedTrack.swift`. Vale `let page = shownArtist ?? page(for: entry)` con `page.shown`. Además, no compilará hasta añadir `.libraryArtist` al `case .shelves, .artist, .placeholder` de `PageListing.swift`.
- **`trabajo/fase-9-acciones`:** las dos añaden «…» a la cabecera del artista (`ArtistActions.swift`). Vale el de aquí, que va a la izquierda y sirve también para la biblioteca.
- **`trabajo/fase-9-calidad`:** un trozo de `SelfTest.swift`.
- **`trabajo/fase-9-textos`:** `PreviewData.swift` y `CatalogPageTests.swift`.
- **Textos y `L10n.swift`:** bloques al final de cada archivo. Van los dos.

## Sin comprobar

- **Los antetítulos y el encabezado de las categorías con respuestas reales** recientes. Las pruebas usan respuestas guardadas.
- **Una biblioteca grande de verdad:** las cifras son con 300 artistas inventados.
- VoiceOver en marcha: se ha leído el árbol de accesibilidad, no se ha escuchado.
- El tabulador con la app delante, tanto en Artistas como en la carátula del último lanzamiento y las capas de Buscar.
- El arrastre del ratón y el movimiento, a ojo.

## Por decidir

- Doble clic o Intro en un artista **reproduce todo lo suyo**. No se ha mirado qué hace Música.
- «Todos los artistas» enseña **la rejilla de álbumes**, no todas las canciones seguidas.
- El artista elegido **no se recuerda** al cerrar la ventana.
- La estrella es **ocre** en claro: el amarillo no se veía.
- El color de la foto bajo la barra lateral, por sus 17 a 19 MB y el contraste en claro.
- El aviso de «se enseña lo guardado» lleva «Reintentar» **en todas las páginas**, no solo en Buscar.

## Cómo deshacerlo

- **Artistas en rejilla:** en `PageView.swift`, quitar la línea de `LibraryArtistsPage`. Cada artista abre entonces su página nueva.
- **El color bajo la barra lateral:** quitar `backgroundExtensionEffect` en `ArtistPage.swift`.
- **La estrella amarilla:** en `FavoriteStar.swift`, devolver siempre el amarillo en `FavoriteStarColor`.
- **Una cosa suelta:** cada una es una confirmación; `git log --oneline 556b929..trabajo/fase-9-portada`.
