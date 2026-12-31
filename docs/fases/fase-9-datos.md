# Fase 9: base de datos, sincronización y edición de la biblioteca

Arreglos de la revisión del 30 de diciembre de 2026 antes de la 0.1. Rama `trabajo/fase-9-datos`, desde `3db0822`.

**Estado:** hecho y probado con una biblioteca inventada del tamaño real y un Apple Music de mentira. No se ha abierto la app
real ni se ha tocado ninguna cuenta. Lo que depende de cómo contesta Apple está en «Sin comprobar».

## Qué cambia para quien usa Presto

| Antes | Ahora |
| --- | --- |
| Una canción añadida desde Presto se quedaba sin álbum ni artista, y su álbum sin género, fecha ni reseña | Se queda con los datos de Apple en cuanto llegan |
| Una playlist larga puesta desde su tarjeta sonaba solo hasta la canción 100 | Suena ya, y el resto se añade a la cola al llegar |
| Al quitar un álbum desde su página salía «No se ha podido actualizar» | La página pasa a la del catálogo, o dice que ya no está |
| Un artista del que no quedaba nada seguía en Artistas, con la página vacía | Desaparece en el acto |
| Un título corregido por Apple, o editado en otro dispositivo, no llegaba nunca | Llega como mucho en una semana |
| Una playlist que Apple no sabía dar dejaba la sincronización repitiéndose cada 30 segundos | Se aparta y se prueba de vez en cuando; lo demás sigue |
| Crear una playlist y perder la respuesta decía «no se ha podido», y repetirlo creaba dos | Se avisa de que puede que se haya hecho, y se comprueba solo |
| No se podía buscar «÷», ni «駆ける» dentro de «夜に駆ける», ni completar «the we» | Se encuentran |
| Al cerrar la sesión, los títulos seguían dentro del fichero de la base | No queda ninguno |

## Punto por punto

La primera columna es el número del hallazgo en la revisión.

### Datos

| | Qué | Commit |
| --- | --- | --- |
| datos 0, 4 | Lo que se añade lleva una marca (`isLocal`) hasta que llega la fila de Apple; antes se daba por conocida y no se pedía | `ab9f1a1` |
| datos 1 | En Artistas y en la búsqueda salen los que tienen algo en la biblioteca, igual que ya hacían los álbumes | `d52296d` |
| datos 2 | El bucle lee la biblioteca entera cuando hace una semana de la última vez | `888b237` |
| datos 3, red 3 | Un fallo de una sola playlist o carpeta se apunta y se sigue. Se prueba otra vez a los 5 minutos, doblando hasta un día, o en cuanto cambie. La espera entre vueltas solo crece si falla Apple: sin red o sin sesión sigue en 30 segundos | `3961186`, `be404ba` |
| datos 5 | Un total que no cuadra por lo que acaba de hacer el usuario no obliga a releer la lista | `c9d8443` |
| datos 6 | La descripción o la carátula borradas en otro dispositivo se borran aquí | `0e51e4d` |
| datos 7, 8, 9 | Artículos, números, signos y títulos sin espacios en la búsqueda | `9d56f26` |
| datos 10 | Al olvidar la cuenta se sobrescribe lo borrado, se devuelve el espacio y se recorta el WAL | `f9e6279` |

### Cuenta y órdenes

| | Qué | Commit |
| --- | --- | --- |
| red 5 | Una orden sin respuesta o con un 5xx se deshace, se avisa de que puede haberse hecho y se sincroniza en el acto y a los 20 segundos | `627f12b` |
| concurrencia 0 | Reabrir la ventana con otra cuenta empieza de cero. El sistema cancela al cerrarla la tarea que escuchaba el cambio | `06b3678` |
| concurrencia 4 | Un fallo de la cuenta anterior no deshace nada de la nueva | `627f12b`, `f9e6279` |
| concurrencia 7 | La sincronización y el editor comparten la comprobación de la cuenta | `627f12b` |
| calidad 6 | Lo que no se puede guardar en la base se registra y se repite | `627f12b` |
| calidad 7 | Si no se puede borrar lo de la cuenta anterior, la base se crea de nuevo en el próximo arranque | `d8babf9` |

### Páginas

| | Qué | Commit |
| --- | --- | --- |
| estados 0 | Tarjeta, cabecera o fila de una página a medio llegar: suena lo que hay y se añade lo que falta. El botón «Aleatorio» espera a tenerlo todo; con el aleatorio de la barra ya puesto, suena en el acto y lo que llega se reparte al azar entre lo pendiente | `f41120c`, `2ba19b1` |
| estados 2 | Lo quitado de la biblioteca con su página abierta pasa a su versión del catálogo, desde donde se puede volver a añadir. Si no la hay, «Ya no está en tu biblioteca» | `56ef86d` |
| estados 4 | Lo que se quita durante un ⌘R desaparece en el acto | `676a28c` |
| estados 7 | Fijados y Hechos para ti dejan de enseñar lo quitado, y preguntan a Apple en la próxima visita, también tras reabrir la app. A la vista, preguntan una vez por sincronización, al acabar | `ac8cde5`, `ce3fe4c`, `ecf9b5d` |
| rendimiento 1 | Tras una orden solo se relee la página visible; las demás, al pedirlas | `a92065d` |

### Código y pruebas

| | Qué | Commit |
| --- | --- | --- |
| calidad 5, 29, 30 | Los identificadores, la carátula y el género «Música» se deciden en un solo sitio (`MusicID`) | `83f5067` |
| calidad 31 | El reparto a quien escucha está en `Broadcast` | `d298f42` |
| calidad 36 | Usar una carpeta temporal por no haber otra queda en el registro | `8326572` |
| pruebas 0, 10, 11 | Listas cortadas, listas sin total y órdenes sobre una playlist sin confirmar | `9fe5d1d` |

## Lo que no era como decía la revisión

- **estados 7, Vídeos musicales:** no hace falta. Quitar un vídeo desde Presto no hace nada
  (`LibraryEditor+Targets.swift`: `removeFromLibrary where song.isVideo: break`), y su menú no lo ofrece.
  Ya se puede: ver [fase-9-acciones.md](fase-9-acciones.md).
- **rendimiento 1:** el arreglo propuesto (leer en segundo plano) rompía `lasPáginasYLaBarraLateralCambianEnElActo`: al volver
  a una página se habría visto lo de antes. Se marca y se lee al pedirla.
- **calidad 31:** dos de las seis copias se quedan. `LibraryRouteLoader` y `SidebarFeed` guardan además una tarea por oyente.

## Migraciones

| Versión | Qué añade |
| --- | --- |
| 5 | `isLocal`, en canciones y álbumes añadidos desde Presto |
| 6 | `fullSyncAt`, cuándo se leyó todo por última vez |
| 7 | Vuelve a hacer el índice de búsqueda, una sola vez |

La prueba de migración parte de cada una de las versiones anteriores.

## Cifras

Biblioteca inventada de 3.050 canciones, 800 álbumes y 450 artistas, en Debug y con el Mac ocupado.

| Qué | Cuánto |
| --- | --- |
| Rehacer el índice de búsqueda, una vez, al abrir la 0.1 por primera vez | 1,1 s |
| Lectura semanal de la biblioteca entera | unas 130 peticiones, 17 s en segundo plano |
| Peticiones que se ahorran tras añadir un álbum, por no releer las canciones | unas 30 |
| Lista de artistas, ahora que se mira si tienen algo | 1,1 ms |

El ahorro de rendimiento 1 no se ha medido en milisegundos: la prueba cuenta lecturas.

## Pruebas

`swift test`: 1.375 pruebas, todas bien. Cada cambio de comportamiento se ha visto fallar quitando el arreglo, salvo
calidad 36, que solo escribe en el registro, y las pruebas que cubren algo que ya funcionaba, que se han visto fallar
estropeando el código que vigilan.

Autoprueba con ventana, en Debug: `mini`, `pages` y `sidebar`, todo correcto.

Las pruebas de reproducir desde las páginas y las de vídeo esperaban cinco segundos de reloj y fallaban con el Mac cargado. Ahora
esperan por turnos.
`signingInWhileForgettingWaits` falló una vez por la misma causa y pasó a solas.

## Sin comprobar

**31-12-2026:** la edición y la migración ya se han probado con una cuenta y una base de verdad: [fase-9-prueba-real.md](fase-9-prueba-real.md).

- **Con la cuenta real:** nada. En particular, que Apple conteste con lo que se supone al pedir algo recién quitado, cuánto
  tarda en reflejar un cambio y si alguna vez manda las playlists sin total.
- **El aviso «Ya no está en tu biblioteca»:** probado su contenido, no visto en pantalla.
- **Disco lleno:** se simula el fallo de escritura.
- **La migración con la base de una persona:** solo con la inventada.

## Para decidir

1. **Cada cuánto se lee todo.** Una semana: `LibrarySynchronizer.fullSyncInterval`.
2. **Artistas sin nada.** Ya no salen en Artistas, aunque Apple los siga dando.
3. **Si no se puede borrar lo de la cuenta anterior,** el próximo arranque empieza sin caché ni biblioteca y las vuelve a leer.
4. **Órdenes sin respuesta.** Se deshacen en pantalla y se avisa. La alternativa era dejarlas puestas hasta comprobarlo.

## Cómo deshacerlo

Cada punto es un commit: `git revert <commit>`. Con `ab9f1a1`, `888b237` y `9d56f26` hay que conservar la migración o partir de
una base nueva: Presto no abre una base de una versión posterior a la suya.
