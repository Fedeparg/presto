# Estado del proyecto

Versión 0.1.0, en desarrollo temprano. Aquí está qué funciona, qué no y qué viene. El porqué de cada cosa está en los diarios de [fases/](fases/README.md); cómo compilarla, en [COMPILAR.md](COMPILAR.md).

## Qué funciona

| Parte | Qué hay |
| --- | --- |
| Catálogo | Inicio, Novedades, Radio, «Ver todo» y páginas de álbum, playlist y artista |
| Biblioteca | Canciones, álbumes, artistas y playlists en una base de datos local, sincronizada en segundo plano |
| Búsqueda | En Apple Music, con sugerencias, o en la biblioteca, sin red |
| Reproductor | Cola con historial, reordenar y quitar, aleatorio, repetir, volumen, teclas multimedia y radio en directo |
| Letra | Sincronizada, con relleno progresivo; en panel, a ventana completa y en el minirreproductor |
| Edición | Favoritos, añadir y quitar música, y crear, renombrar y borrar playlists |
| Vídeo | Videoclips en su propia ventana y carátulas animadas |
| Ventanas | Minirreproductor con letra y cola, y Ajustes: cuenta, tamaño del texto, carátulas animadas, edición de la biblioteca y ventanas siempre delante |
| Accesibilidad | Etiquetas de VoiceOver, teclado, texto del 100 al 200 % y Reducir movimiento |
| Idiomas | Español e inglés |

## Qué no hace

- **Lossless, Dolby Atmos y AutoMix:** el motor público de Apple no los da. La calidad es AAC a unos 256 kbps.
- **Descargas:** MusicKit no las ofrece a otras apps ([DESCARGAS.md](DESCARGAS.md)).
- **Botón de AirPlay:** la salida se elige en el Centro de control.
- **Funcionar sin suscripción** a Apple Music, ni en un Mac con Intel.

## Limitaciones conocidas

- Una canción repetida en una playlist no se puede quitar: la API no distingue cuál de las dos es.
- Las carátulas que alguien ha subido a sus propias playlists pueden dejar de cargar a las 24 horas, hasta que se abre la playlist.
- Los videoclips y las canciones no se mezclan en una misma cola, y algunos vídeos solo llegan a 640 × 360.
- En una ventana muy pequeña con el texto muy grande, los títulos de las tarjetas se quedan en unas letras.
- Los iconos de la barra lateral y de la cápsula del reproductor no crecen con el tamaño del texto.
- La app no está notarizada: macOS la bloquea la primera vez y hay que autorizarla a mano.
- Depende del token público de la web de Apple Music y de una API que en parte no está documentada. **Puede dejar de funcionar en cualquier momento.**

## Rendimiento

Última medición completa: 30-12-2026, commit `caecf79`, en un M1 Pro con macOS 27.3 y la pantalla bloqueada. **Es anterior a la interfaz actual** (fase 8), así que hay que repetirla. El método y el histórico están en [MEDICIONES.md](MEDICIONES.md).

| Medida | Objetivo | Medido | |
| --- | --- | --- | --- |
| Arranque con caché hasta Inicio pintado | < 400 ms | 446 ms | No cumple |
| Volver a una sección ya visitada | < 50 ms | 73 ms (máx. 106) | No cumple |
| Primera visita a una sección | | 85 ms | |
| Abrir un álbum | | 65 ms | |
| Del clic a que suena, canción sin preparar | | 1,3–1,5 s | |
| Del clic a que suena, tras un rato con el ratón encima | | 0,10 s | |
| Pausa / reanudar | | 4 ms / 52–63 ms | |
| Memoria en reposo | | 45 MB | |
| Memoria con una canción sonando | < 150 MB | 111 MB (app 43 + servicio de audio 68) | Cumplía |

Los 150 MB fueron un tope hasta la fase 8. Las carátulas animadas gastan más y se decidió medir la memoria sin que bloquee: una cuadrícula con 15 a la vez son unos 96 MB más ([detalle](fases/fase-8-caratulas-animadas.md)). Se apagan en Ajustes.

No hay una comparación publicada con la app Música.

## Sin comprobar

- **macOS 26.** Es el mínimo con el que se compila, pero solo se ha probado en macOS 27.3.
- **VoiceOver de viva voz.** Se comprueba lo que la app le ofrece, no cómo se oye.
- **Los ajustes de accesibilidad del sistema** (contraste, transparencia, Reducir movimiento) activados de verdad: se prueban simulados.
- **Bibliotecas muy grandes.** La velocidad se ha medido con unas 3.000 canciones.
- **Cerrar sesión y cambiar de cuenta** con cuentas reales: probado con datos inventados.
- **El coste de la interfaz actual** en procesador y memoria, con el Mac en reposo.

## Qué viene

1. Repetir las mediciones con la interfaz actual y optimizar el arranque, la vuelta a una sección y las animaciones.
2. Probar en macOS 26.
3. Conservar las carátulas subidas a playlists cuando caduca su dirección.
4. Lo que se proponga en las [incidencias del repositorio](https://github.com/Fedeparg/presto/issues). Está abierto a sugerencias.
