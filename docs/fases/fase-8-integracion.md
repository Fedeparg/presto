# Fase 8: integración

Rama `trabajo/fase-8-integracion`, desde `fase-8-interfaz` (`952d9a5`). Junta cinco ramas que se hicieron a la vez y el icono. Cada una tiene su documento; aquí solo está lo que ha pasado al unirlas.

## Qué se ha fusionado

| Pieza | Rama | Hasta | Fusión |
| --- | --- | --- | --- |
| [Auditoría](fase-8-auditoria.md) | `trabajo/fase-8-auditoria` | `4f8baac` | `b559bb5` |
| [Reproductor y cola](fase-8-reproductor.md) | `trabajo/fase-8-reproductor` | `d23b852` | `11149e7`, `d02fd9a` |
| [Canciones, álbum y artista](fase-8-paginas.md) | `trabajo/fase-8-paginas` | `8449b8d` | `8390c8b` |
| [Barra lateral](fase-8-barra-lateral.md) | `trabajo/fase-8-barra-lateral` | `f53ff82` | `62f92bf`, `bd9fe96` |
| [Carátulas animadas](fase-8-caratulas-animadas.md) | `trabajo/fase-8-caratulas` | `e0dfe3d` | `5b2f6ac`, `de9b4ed` |
| [Icono](../../design/icono/README.md) | `diseno/icono` | `e8276c1` | `a602b10` |
| Bloqueo al acabarse una canción | `fase-8-interfaz` | `3bb1285` | `56dd128` |

## Cómo se han resuelto los choques

Cada rama manda en su zona. Donde dos pedían cosas distintas:

| Dónde | Qué pedía cada una | Qué ha quedado |
| --- | --- | --- |
| Cola y letra | Auditoría: columna lateral del sistema. Reproductor: panel propio y barra que se aparta | La columna del sistema con la cola del reproductor dentro. La barra va sobre toda la ventana y no se mueve |
| Posición a pantalla completa | Auditoría: `Slider`. Reproductor: línea propia que no salta si cambia la canción | El `Slider` con la regla del reproductor (`PlaybackScrub`) |
| Carátula del álbum en VoiceOver | Páginas: oculta. Carátulas: «Carátula de X» | «Carátula de X», con vídeo o sin él |
| Cabecera del artista | Páginas: estrella y botón de reproducir. Carátulas: vídeo y fondo oscurecido | Todo. El fondo oscurecido cubre también los botones |
| Artista sin foto | Base: página de estantes. Páginas: cabecera sin foto | La de páginas |
| Tarjetas | Auditoría: crecen con el texto. Barra lateral: apaisadas en los videoclips. Carátulas: las mezclas se mueven | Las tres cosas; el vídeo usa la forma de su tarjeta |
| Animaciones | Auditoría y páginas traían cada una su `Motion.swift` | Uno solo, el de la auditoría, con el cambio de símbolo de páginas |
| Doble clic en la cola | Páginas proponía `DoubleTapDetector` para los gestos de la cola antigua | No hace falta: la cola es una `List` y el doble clic es el del sistema, con el plazo del usuario |

## Fallos que solo salían al juntarlas

| Fallo | Causa | Arreglo |
| --- | --- | --- |
| Cerrar y abrir la cola en menos de 0,3 s la cerraba sola, o dejaba la columna abierta y vacía | `.inspector` escribe en su `Binding` al acabar cada animación | `PanelPresentation`, con pruebas |
| Reabrir una cola de 2.000 recorrida hasta el final paraba la app 6 s y gastaba 1 GB | La `List` saltaba al principio mientras se abría la columna y el sistema medía todas las filas | La cola vuelve al principio al cerrarse. Comprobación nueva en el autotest: menos de un segundo; tarda unos 50 ms |
| Abrir la letra a pantalla completa recolocaba toda la página de debajo | La columna se cerraba y la página se ensanchaba | La columna se queda. Hasta ver la letra, de 117 a 75 ms |
| Al cambiar de cuenta quedarían las estrellas de la anterior | Favoritos es de páginas y el olvido de la cuenta, de la barra lateral | `FavoriteFeed.reset()` tras vaciar la biblioteca, con prueba |

Lo de la letra viene de la rama de la auditoría. No se veía porque el autotest no contaba los repintados en Release hasta `952d9a5`.

## Pegamento

- Orden «Favorito» en el menú Controles, para la canción seleccionada. Sin atajo, como en Música.
- En el autotest, Álbumes y Canciones son ahora las filas 8 y 9 de la barra lateral. La barra del reproductor tiene diez botones: AirPlay se oculta y «…» es un menú.
- `SidebarElement` es el lector de accesibilidad de la barra lateral: el de páginas se llamaba igual.
- El autotest de carátulas espera a que el árbol de accesibilidad esté montado antes de comparar.

Comprobaciones que ya no están, y por qué: las de arrastrar y quitar en la cola antigua (las sustituyó el reproductor al pasar a `List`), «abrirla no repinta la página» (la auditoría la cambió por «no vuelve a cargar la página») y la del artista sin foto (páginas).

## Verificación

@@VERIFICACION@@

## Pendiente

- **Ajustes.** No hay escena `Settings`: pulsar la cuenta en la barra lateral no abre nada. `openSettings()` solo está probado con un doble.
- **Carátulas de playlists subidas por el usuario.** Su dirección caduca a las 24 horas y solo se renueva al cambiar o abrir la playlist. Además se descargan enteras también para las miniaturas (una pesa 16 MB). Propuesta: renovarlas una vez al día en la sincronización y guardarlas por la dirección sin firma, en `Artwork/`.
- **Arranque sin ventana.** En una de ocho aperturas de la app real, justo después de cerrarla con una señal, no hubo ventana visible en 20 segundos. Sin causa. No se ha intentado reproducir aquí: la app no se ha abierto.
- **`PRESTO_SELFTEST_FRONT=1` con el ejecutable suelto** no pone la app delante, y lo que lo necesita se salta diciendo «Todo correcto». Hay que convertir ese salto en un fallo, y hacer esas pasadas desde un `.app` abierto con `open`.
- **Tamaño del texto** en la barra lateral, las carátulas, las páginas y el reproductor: solo lo siguen las vistas de la auditoría.
- **A 760 puntos con un panel abierto** la cabecera del álbum se corta. Ya lo decía la auditoría.
- **Reabrir la columna mientras se cierra** espera a que el sistema acabe, unos 0,3 s.
- **Código que ya no usa nadie**: `SliderScrub` (con sus pruebas), `PlaybackLine`, `PlayerBarOverlay.width` y `trailingInset`. Se quita cuando acaben las ramas que lo tocan.
- **Migraciones.** Aquí se llega a la `v3`. `trabajo/fase-8-artista` trae `v4-library-awaited-albums`: si otra rama añade una `v4`, hay que ordenarlas.
- **Por entrar:** `trabajo/fase-8-artista`, `trabajo/fase-8-busqueda-ambito` y `trabajo/fase-8-videoclips`.
- Rendimiento sin medir: el Mac estaba cargado. Lo que hay que medir está en el documento de cada rama.
