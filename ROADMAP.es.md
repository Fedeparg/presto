# Hoja de ruta

[English](ROADMAP.md) · Español

Aquí está en qué se trabaja en Presto, qué podría venir después y qué no se va a hacer, con el motivo.
**No hay fechas ni promesas**, y el orden dentro de cada lista no es una prioridad estricta.

**Presto está abierto a sugerencias.** Si falta algo que necesitas, o tú lo ordenarías de otra manera,
[dilo](#cómo-proponer-algo). Lo que funciona hoy está en el [README](README.es.md) y, con más detalle, en
[docs/ESTADO.md](docs/ESTADO.md).

| Etiqueta | Qué significa |
| --- | --- |
| **Siguiente** | Lo más útil que se puede hacer ahora. En mucho de esto se puede echar una mano |
| **Más adelante** | Merece la pena, pero nadie está con ello |
| **No previsto** | No se va a hacer, o no se puede tal como están las cosas. Se dice por qué |

Lo que empieza por **Comprobar** está construido pero solo se ha probado con datos inventados, o no se ha probado. En buena
parte de ello puedes ayudar sin escribir código.

## Qué limita el proyecto

- **No hay cuenta de Apple Developer de pago.** Por eso la app no está notarizada, macOS la bloquea la primera vez que la abres y
  Presto usa el token público del reproductor web de music.apple.com en lugar de uno propio.
- **Parte de la API no está documentada.** Apple puede cambiarla, o cambiar el token de la web, en cualquier momento, y Presto
  dejaría de funcionar. Apple no ha aprobado este uso.
- **El sonido lo pone el reproductor de Apple**, a través de MusicKit. Presto solo puede reproducir lo que ese reproductor ofrece.
- **Se ha probado en un solo Mac** (Apple silicon, macOS 27.3) y con una sola cuenta. Una parte solo ha funcionado con datos inventados.

## Reproducción

**Siguiente**

- Arreglar que la ventana se quede parada cuando una canción da paso a la siguiente. Puede llegar a 1,7 segundos, sobre todo si se ha
  abierto la cola; la música no se corta. La causa se conoce: mitad de Presto y mitad de macOS.
- Comprobar de oído que un álbum suena sin cortes y cómo suena el fundido con distintas duraciones. Hasta ahora se ha comprobado
  por lo que dice el reproductor del sistema.
- Comprobar la reproducción automática y las emisoras creadas a partir de una canción o un artista: nunca han sonado con una cuenta real.
- Comprobar las teclas multimedia con la ventana de vídeo, las sesiones largas y la escucha por AirPlay.
- Empezar antes: una canción pulsada sin más tarda más de un segundo. Dejar antes el ratón encima ahorra casi toda la espera, así
  que el botón de reproducir de un álbum o una playlist podría preparar también la primera canción.

**No previsto**

- **Un botón de AirPlay.** En el Mac, el botón de Apple solo dirige el sonido que reproduce la propia app, no el que reproduce MusicKit. La
  salida se elige en el Centro de control.
- **Sin pérdida, Hi-Res, Dolby Atmos y AutoMix.** El reproductor que Apple ofrece a otras apps no los da. El sonido es AAC a
  unos 256 kbps.
- **Apple Music Sing y SharePlay.** Apple no los ofrece a una app como esta.

## Biblioteca

**Siguiente**

- Comprobar desde Presto, con una cuenta real: fijar canciones, álbumes y artistas, las carpetas de playlists, arrastrar y soltar,
  «Sugerir menos» y añadir videoclips.
- Comprobar el cierre de sesión y el cambio de cuenta con cuentas reales.
- Reordenar playlists de más de 100 canciones, o con canciones que no están en tu biblioteca. Hoy Presto no lo ofrece, porque una
  canción que Apple rechazara se perdería.
- Comprobar bibliotecas muy grandes: la mayor que se ha probado tiene unas 3.000 canciones.

**Más adelante**

- Una página para cada carpeta de playlists.
- Marcar videoclips como favoritos, y fijarlos.

**No previsto**

- **Quitar una sola copia de una canción que está dos veces en una playlist.** La API de Apple no distingue una de otra.
- **Comprar en iTunes Store y sincronizar con dispositivos.** Apple no lo ofrece a una app como esta; lo hace Música.

## Búsqueda

**Siguiente**

- Comprobar las tiendas de otros países: solo se ha probado una.

## Letra

**Siguiente**

- Comprobar que la letra sincronizada va a tiempo con el sonido. No se ha juzgado de oído.

**Más adelante**

- Comprobar con canciones reales los idiomas que se escriben de derecha a izquierda, las canciones con más de dos cantantes y la
  pronunciación con tiempos por sílaba.

## Videoclips

**Siguiente**

- Comprobar la reproducción, los saltos y la ventana de vídeo con más vídeos y cuentas: en la app solo se ha reproducido uno.

**No previsto**

- **Canciones y vídeos en la misma cola.** MusicKit no tiene vídeo en el Mac, así que los vídeos usan otro reproductor.
- **Elegir más calidad de la que Apple manda.** Algunos vídeos solo llegan a 640 × 360.
- **Imagen en imagen.** En el Mac, Apple no deja que una app la encienda en la vista web que reproduce los vídeos. A cambio, la ventana de
  vídeo se puede quedar delante de las demás.

## Descargas y sin conexión

No hay código de esto. La investigación está en [docs/DESCARGAS.md](docs/DESCARGAS.md).

**Siguiente**

- Una prueba que decide el camino: si Presto puede reproducir, sin red, canciones que descargaste con Música. Necesita un pequeño
  modo de prueba que aún no existe, y hay que pasarla a mano, con la red cortada.
- Comprobar qué enseña la app cuando arranca sin red, con una cuenta real.

**Más adelante**

- Si la prueba sale bien: una marca «Descargado», un filtro y un modo sin conexión con sonido. Descargar se seguiría haciendo en
  Música.
- Si sale mal: un modo sin conexión para recorrer tu biblioteca, las carátulas y las letras guardadas, con un aviso claro.

**No previsto**

- **Un botón de descargar en Presto.** MusicKit no ofrece descargas a otras apps, el acuerdo de desarrolladores no las permite y
  extraer el audio protegido queda descartado.

## Accesibilidad

Hay etiquetas, acciones, control con el teclado, tamaño de texto ajustable y Reducir movimiento. Lo que Presto le da a VoiceOver está comprobado; cómo suena, no.

**Siguiente**

- Comprobar con VoiceOver de oído, y con Aumentar contraste, Reducir transparencia y la navegación con teclado activados.
- Con el texto muy grande en una ventana pequeña, que los títulos no se partan a media palabra.

**Más adelante**

- Que los iconos de la barra lateral y del reproductor crezcan con el texto.

## Rendimiento y estabilidad

Las cifras de esta versión, comparadas con Música, están en el [README](README.es.md#rendimiento).

**Siguiente**

- Quitar la parada de la ventana al pasar de una canción a la siguiente.
- Medir contra Música lo que falta: abrir un álbum, buscar, volver a una página y la memoria con música sonando.
- Gastar menos procesador con Inicio a la vista y sin tocar nada: hoy es casi el doble que Música. Casi todo es reproducir las ilustraciones dinámicas; una opción es
  pararlas tras un rato sin actividad.
- Enseñar Inicio antes de 400 ms desde que se abre, y volver a una página ya visitada en menos de 50 ms. Las medidas hechas antes de
  la interfaz actual no llegaban a ninguno de los dos objetivos.

**Más adelante**

- Abaratar en procesador las animaciones, como la de la letra sincronizada.
- Medir el gasto de batería de las ilustraciones dinámicas.

## Interfaz, menús y ventanas

**Siguiente**

- Comprobar a mano los menús, los atajos y el arrastre, con la app delante.
- Comprobar la primera ejecución en un Mac que nunca haya abierto Presto: el permiso, sin cuenta y sin suscripción.

**Más adelante**

- Volver a abrir en la sección en la que estabas.
- Minirreproductor: búsqueda, y cambiar de tamaño con la ilustración grande.

## Distribución y seguridad

**Siguiente**

- Compilar y pasar las pruebas automáticamente en GitHub.
- Comprobar macOS 26. Es la versión mínima, pero Presto solo se ha ejecutado en macOS 27.3. Los avisos son muy bienvenidos.

**Más adelante**

- Avisar de que hay una versión nueva. Hoy se descarga a mano, y macOS pide autorizar cada versión nueva otra vez.
- Averiguar si Presto se puede compilar y usar en un Mac con Intel. Hoy solo se admite Apple silicon.

**No previsto**

- **Notarización y un token de desarrollador oficial**, salvo que el proyecto llegue a tener una cuenta de Apple Developer de pago.
- **Otras plataformas.** Presto es una app de Mac hecha con los frameworks de Apple; ser multiplataforma se descartó desde el
  principio.

## Para quien quiera contribuir

Trabajo que no se ve al usar la app, pero que facilita lo demás. Lee antes [CONTRIBUTING.md](CONTRIBUTING.md).

**Siguiente**

- Unas pocas pruebas siguen dependiendo del reloj real y pueden fallar con el Mac ocupado.
- La prueba automática de la interfaz, en segundo plano, deja sin probar los atajos y los clics en la barra lateral. Lo dice, pero acaba como si todo hubiera ido bien.

## Cómo proponer algo

No hace falta saber programar, y puedes escribir en español o en inglés. Mira antes las
[incidencias abiertas](../../issues) y usa una de las dos plantillas:

- [**Sugerencia**](../../issues/new?template=suggestion.md): ideas, mejoras y comparaciones con Música. Cuenta qué te gustaría
  poder hacer y cómo lo resuelves hoy.
- [**Fallo**](../../issues/new?template=bug.md): algo no funciona. Incluye los pasos y tus versiones de Presto y macOS.

No pegues nunca tokens, cabeceras de peticiones ni registros de red. Si quieres ayudar con algo de esta página, abre una
incidencia diciendo con qué, para que dos personas no hagan lo mismo.
