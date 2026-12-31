# Fase 9 — Integración final

Rama `trabajo/fase-9-integracion-final`, desde `1654d55`. Junta las tres últimas ramas de la 0.1. Cada una tiene su documento; aquí está lo que ha pasado **al juntarlas**.

| Orden | Rama | Hasta | Fusión | Archivos con choques |
| --- | --- | --- | --- | --- |
| 1 | `fase-9-cierre-posicion` (el cierre al leer la posición y la [prueba real](fase-9-prueba-real.md)) | `83d68b6` | `f4f4161` | 3 |
| 2 | [`fase-9-paginas`](fase-9-paginas.md) | `2c1bd9f` | `b53ba02` | 20 |
| 3 | [`fase-9-reproductor`](fase-9-reproductor.md) | `1652121` | `0e86e7c` | 19 |

No hay claves de texto repetidas y las dos lenguas tienen las mismas.

## Donde había dos soluciones queda una

| Qué | Las dos | Queda |
| --- | --- | --- |
| Lo que una página pide al motor y a la biblioteca | Integración: un protocolo con órdenes nuevas. Páginas: `PageSource` partido en cuatro, sin valores por defecto | **El partido,** con las órdenes nuevas dentro (`createStation`, `credits`, `organizeSidebar`, `moveTracks`) y el sitio de la cola (`QueuePlace`) |
| Escribir para saltar a una fila | Un `TypeSelect` en Artistas y otro en las listas | **El de páginas,** que no cuenta espacios ni artículos |
| La cuenta del contraste entre colores | Una en las tarjetas de Inicio y otra en el color de la carátula | **La de `CoverPalette.swift`** |
| La estrella de favorita | Integración: amarilla en oscuro y ocre en claro. Páginas: cambia sobre un color en el que no se vería | **Las dos:** los colores de la integración, y el cambio de páginas |
| El color de lo elegido | Artistas llevaba el suyo | **`SelectionInk`,** como las demás listas |
| Arrastrar a la cola | Integración y reproductor, cada uno el suyo | **El de la integración,** que ya lo tenía todo, con las animaciones del reproductor |
| Dónde va la cápsula | Integración: con el modo claro u oscuro de la página. Reproductor: centrada con un margen calculado | **Las dos cosas** |
| «MÁS» en la descripción | Un texto propio en mayúsculas y otro normal | **El normal,** puesto en mayúsculas al pintarlo. VoiceOver lo lee en minúsculas |

## Lo que git no marcaba

| Qué pasaba | Cómo queda | Prueba |
| --- | --- | --- |
| El **campo de buscar de la página tapaba la reproducción automática** de la cola: llega hasta la columna del panel, y el botón iba en la barra de título | El botón va debajo de la barra | Autotest, parte `player`: «reproducción automática encendida» |
| En una playlist **ordenada o en la que se busca** se podía mover una canción, a un sitio que no era el que se veía | No se mueve, ni arrastrando ni desde el menú | `enUnaListaOrdenadaOFiltradaNoSeMueveNada` |
| **Artistas en dos columnas**: buscar u ordenar cambiaba el elegido, o deshacía las columnas si no había resultados | El elegido y las columnas se quedan | `searchingTheListKeepsTheArtistBeside` |
| Su columna de álbumes **heredaba el orden** elegido en Álbumes, que allí no se puede cambiar | Va en el suyo | `everybodysAlbumsComeInTheirOwnOrder` |
| Lo que se **suelta en medio de la cola** se anunciaba como «al final» | No se anuncia | `droppedInTheMiddleIsNotAnnounced` |
| Una **canción fijada** que se suelta en la cola iba con la página que se estuviera viendo | Va con la suya, como desde su menú | `fromTheSidebar` |
| De una lista **ordenada o filtrada** a la cola | Entran las que se ven, en ese orden | `fromAnArrangedList` |

## Choque a choque

- **1, cierre al leer la posición.** `PlayerBackend` y `PlaybackCheck`: los de la rama. El reproductor de MusicKit solo se toca desde el hilo principal, y el archivo importa MusicKit sin `@preconcurrency`. La nota sobre `@unchecked` pasa a `ExternalTokenProvider`. Índice de fases: las dos filas. Además, `QueueCheck` usa la espera y los ayudantes comunes, y `Scripts/queue-check.sh` pide el contador de repintados al lanzar.
- **2, páginas.** Lo de las tablas y, además:
  - Los vídeos ya se pueden añadir a una selección, y se conserva «Sugerir menos».
  - Los títulos de las listas vacías y el número de resultados siguen las reglas de los textos.
  - `SelectionInk` pide los colores a AppKit: está en las [excepciones](fase-8-integracion.md).
- **3, reproductor.** Lo de las tablas y, además:
  - Las filas de la cola dicen lo que pasa al quitar, vaciar y mover, también con ⌥↑ y ⌥↓.
  - `NowPlaying.RepeatMode` y `PlaybackQueue`, en la interfaz, pasan a `RepeatDisplay` y `QueueDisplay`.
  - Todos los saltos (barra, letra y minirreproductor) pasan por `PlayerEngine.seek`, así que a todos les vale el agrupado de la rama 1.

## Verificación

El 31-12-2026, en segundo plano, con datos inventados. No se ha abierto la app real, ni reproducido música, ni usado ninguna cuenta.

@@TABLA@@

@@AUTOTEST@@

Capturas miradas, en claro y en oscuro: Inicio, Buscar, un artista, Artistas (también con la cola abierta y buscando), álbum con y sin color, playlist, Canciones (también ordenada, y estrecha con la cola), cola, letra y minirreproductor.

## Pendiente

- **Las pruebas de rendimiento** antes de publicar.
- **La app real, con la cuenta:** ordenar y buscar en la biblioteca, arrastrar a la cola y mover canciones de una playlist.
- **Para decidir:**
  - Con un panel abierto, el campo de buscar queda medio sobre él, y la letra pasa por debajo. Es donde lo pone el sistema ([páginas](fase-9-paginas.md#para-decidir), punto 6).
  - Lo que deja abierto el [documento del reproductor](fase-9-reproductor.md).
- **Compilar el paquete entero en Release falla:** `EngineTestSupport` usa `@testable`. No afecta a la app. Para el autotest, `--product UIPreview`.
