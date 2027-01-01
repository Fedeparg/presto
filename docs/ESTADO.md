# Estado del proyecto

Versión 0.1.0 beta, en desarrollo temprano. Aquí está qué funciona, qué no y qué viene. El porqué de cada cosa está en los diarios de [fases/](fases/README.md); cómo compilarla, en [COMPILAR.md](COMPILAR.md).

## Qué funciona

| Parte | Qué hay |
| --- | --- |
| Catálogo | Inicio, Novedades, Radio, «Ver todo» y páginas de álbum, playlist y artista |
| Biblioteca | Canciones, álbumes, artistas en dos columnas, playlists, carpetas, fijados y videoclips, en una base de datos local sincronizada en segundo plano |
| Listas | Ordenar, buscar en la página, elegir varias canciones y arrastrarlas |
| Búsqueda | En Apple Music, con sugerencias, o en la biblioteca, sin red |
| Reproductor | Cola con historial, reordenar y quitar, aleatorio, repetir, volumen, teclas multimedia y radio en directo. Reproducción automática y fundido entre canciones (experimental), apagados de serie |
| Letra | Sincronizada, con relleno progresivo, y traducción y pronunciación si Apple las da; en panel, a ventana completa y en el minirreproductor |
| Edición | Favoritos, «Sugerir menos», añadir y quitar música y videoclips, fijar, carpetas, y crear, renombrar, reordenar y borrar playlists. Viene encendida |
| Información | «Obtener información» de canciones, álbumes, playlists y videoclips, con créditos; emisoras a partir de una canción o un artista |
| Vídeo | Videoclips en su propia ventana e ilustraciones dinámicas |
| Ventanas | Primera ejecución, minirreproductor con letra y cola, «Ahora suena» en una ventana aparte, y Ajustes: cuenta, tamaño del texto, ilustraciones dinámicas, fundido, cambios en la biblioteca y ventanas siempre delante |
| Accesibilidad | Etiquetas y acciones de VoiceOver, teclado, texto del 100 al 200 % y Reducir movimiento |
| Idiomas | Español e inglés |

Que esté en la tabla no quiere decir que se haya probado con una cuenta: ver [Sin comprobar](#sin-comprobar).

## Qué no hace

- **Lossless, Dolby Atmos y AutoMix:** el motor público de Apple no los da. La calidad es AAC a unos 256 kbps.
- **Descargas:** MusicKit no las ofrece a otras apps ([DESCARGAS.md](DESCARGAS.md)).
- **Botón de AirPlay:** la salida se elige en el Centro de control.
- **Funcionar sin suscripción** a Apple Music, ni en un Mac con Intel.

## Limitaciones conocidas

- **La ventana puede quedarse parada hasta 1,7 segundos cuando una canción da paso a la siguiente**, sobre todo si se ha abierto la cola. La música no se corta. La causa está en [fase-9-prueba-real.md](fases/fase-9-prueba-real.md).
- Una canción repetida en una playlist no se puede quitar: la API no distingue cuál de las dos es.
- Solo se reordenan playlists de hasta 100 canciones, y si todas están en la biblioteca.
- Las carpetas de playlists no tienen página propia, y solo se borran vacías.
- Los videoclips y las canciones no se mezclan en una misma cola, y algunos vídeos solo llegan a 640 × 360.
- En una ventana muy pequeña con el texto muy grande, algunos títulos se parten a media palabra.
- Los iconos de la barra lateral y de la cápsula del reproductor no crecen con el tamaño del texto.
- La app no está notarizada: macOS la bloquea la primera vez y hay que autorizarla a mano.
- Depende del token público de la web de Apple Music y de una API que en parte no está documentada. **Puede dejar de funcionar en cualquier momento.**

## Rendimiento

Medido el 31-12-2026 en un MacBook Pro M1 Pro con macOS 27.3.1, con las dos apps en Inicio y nada sonando. Las tablas completas y el método están en [COMPARATIVA.md](COMPARATIVA.md).

| Medida (medianas) | Música | Presto 0.1 |
| --- | --- | --- |
| Arranque en frío: ventana | 1084 ms | 630 ms |
| Arranque en frío: procesador asentado | 4635 ms | 772 ms |
| Memoria tras un minuto, app y procesos propios | 312 MB | 66 MB |
| Memoria tras un rato delante, igual | 295 MB | 108 MB |
| Procesador en reposo, detrás (% de un núcleo) | 0,17 | 0,02 |
| Procesador en reposo, delante (% de un núcleo) | 12,2 | **22,3** |

**Presto pierde en reposo con Inicio delante:** casi el doble de procesador, y WindowServer también trabaja más. La causa probable son las ilustraciones dinámicas que se mueven a la vez.

Sin medir en esta versión: el objetivo de enseñar Inicio pintado en menos de 400 ms y el de volver a una sección en menos de 50 ms, abrir un álbum, del clic a que suena, y la memoria con una canción sonando.

Los 150 MB fueron un tope hasta la fase 8. Las ilustraciones dinámicas gastan más y se decidió medir la memoria sin que bloquee ([detalle](fases/fase-8-caratulas-animadas.md)). Se apagan en Ajustes.

## Sin comprobar

Con una cuenta real se ha probado, el 31-12-2026, lo que cuenta [fase-9-prueba-real.md](fases/fase-9-prueba-real.md). Falta:

- **Nada se ha oído:** el fundido, los cortes entre canciones y si la letra va a tiempo se han comprobado por lo que dice el reproductor del sistema.
- **Solo con datos inventados o sin probar desde la app:** reproducción automática, emisoras creadas, créditos, «Sugerir menos», fijados, carpetas, arrastrar, reordenar playlists, añadir videoclips y las carátulas subidas a playlists cuando caduca su dirección.
- **Favoritos y añadir canciones sueltas**, con esta versión: se probaron con una anterior.
- **Cerrar sesión y cambiar de cuenta** con cuentas reales, y una cuenta sin suscripción.
- **La primera ejecución en un Mac limpio**, y pulsar reproducir en la variante pública.
- **macOS 26.** Es el mínimo con el que se compila, pero solo se ha probado en macOS 27.3.
- **VoiceOver de oído.** Se comprueba lo que la app le ofrece, no cómo se oye.
- **Los ajustes de accesibilidad del sistema** (contraste, transparencia, Reducir movimiento) activados de verdad: se prueban simulados.
- **Bibliotecas muy grandes.** La mayor probada tiene unas 3.000 canciones.
- **El coste de la interfaz actual** en procesador y memoria.

## Qué viene

1. Medir la versión final y compararla con Música.
2. Que la ventana no se pare al cambiar de canción.
3. Probar lo que falta de la lista de arriba, y macOS 26.
4. Lo demás está en la [hoja de ruta](../ROADMAP.es.md), abierta a sugerencias en las [incidencias del repositorio](https://github.com/Fedeparg/presto/issues).
