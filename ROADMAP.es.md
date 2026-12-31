# Hoja de ruta

[English](ROADMAP.md) · Español

Aquí está en qué se trabaja en Presto, qué podría venir después y qué no se va a hacer, con el motivo.
**No hay fechas ni promesas**, y el orden dentro de cada lista no es una prioridad estricta.

**Presto está abierto a sugerencias.** Si falta algo que necesitas, o tú lo ordenarías de otra manera,
[dilo](#cómo-proponer-algo). Lo que funciona hoy está en el [README](README.es.md) y, con más detalle, en
[docs/ESTADO.md](docs/ESTADO.md).

| Etiqueta | Qué significa |
| --- | --- |
| **En curso** | Se está construyendo en una rama aparte, aún sin fusionar. Puede cambiar o no llegar |
| **Siguiente** | Lo más útil que se puede hacer después. En mucho de esto se puede echar una mano |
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
- **Se ha probado en un solo Mac** (Apple silicon, macOS 27.3). Mucho de ello solo ha funcionado con datos inventados.

## Reproducción

**Siguiente**

- Comprobar con sonido real la cola, siguiente y anterior, el aleatorio, las emisoras, las teclas multimedia y el Centro de
  control, también en sesiones largas y escuchando por AirPlay.
- Comprobar que un álbum suena sin cortes audibles entre pistas.
- Empezar antes: una canción pulsada sin más tarda entre 1,3 y 1,5 segundos. Con el ratón un rato encima tarda 0,1, así que el
  botón de reproducir de un álbum o una playlist podría preparar también la primera canción.
- Crear una emisora a partir de una canción o de un artista.

**Más adelante**

- Seguir con música parecida cuando se acaba la cola, como la reproducción automática de Música.
- Estudiar un botón de AirPlay. Hoy la salida se elige en el Centro de control.
- Fundir una canción con la siguiente. MusicKit marca su ajuste de fundido como no disponible en macOS. Un experimento lo ha
  conseguido con una función privada del sistema, que cualquier actualización de macOS puede romper, y no se ha juzgado de oído.

**No previsto**

- **Sin pérdida, Hi-Res, Dolby Atmos y AutoMix.** El reproductor que Apple ofrece a otras apps no los da. El sonido es AAC a
  unos 256 kbps.
- **Apple Music Sing y SharePlay.** Apple no los ofrece a una app como esta.

## Biblioteca

**En curso**

- Tratar mejor las carátulas que subiste a tus propias playlists: hoy pueden dejar de cargar a las 24 horas.

**Siguiente**

- Seleccionar varias canciones a la vez.
- Una ventana de «Obtener información».
- Arrastrar canciones a una playlist o a la cola.
- Ordenar la lista de Canciones pulsando las cabeceras de sus columnas.
- Buscar dentro de la página que estás viendo.
- Reordenar las canciones de una playlist. Apple acepta el cambio; falta la interfaz.
- «Sugerir menos», junto a los favoritos.
- Cuando añades una canción a una playlist y Apple la añade también a tu biblioteca, enseñarla allí al momento.
- Cuando quitas algo que estaba fijado, sacarlo de la barra lateral al momento.
- Comprobar con datos reales las carpetas de playlists, los artistas y canciones fijados y las bibliotecas muy grandes.
- Comprobar el cierre de sesión y el cambio de cuenta con cuentas reales.

**Más adelante**

- Una vista de artistas de la biblioteca en dos columnas: a un lado los artistas y al otro sus álbumes y canciones.
- Fijar y desfijar desde Presto, y crear carpetas de playlists y meter playlists en ellas. Apple documenta crear una carpeta,
  pero no fijar ni mover, así que eso hay que probarlo antes con cuidado.
- Una página para cada carpeta de playlists.
- Añadir videoclips a la biblioteca, marcarlos como favoritos y quitarlos.
- Enseñar los créditos de una canción.

**No previsto**

- **Quitar una sola copia de una canción que está dos veces en una playlist.** La API de Apple no distingue una de otra.
- **Comprar en iTunes Store y sincronizar con dispositivos.** Apple no lo ofrece a una app como esta; lo hace Música.

## Búsqueda

**Siguiente**

- Comprobar en la app real la escritura y ⌘F.
- Comprobar las tiendas de otros países: solo se ha probado una.

**Más adelante**

- Una disposición más parecida a la de otras apps de Mac: el título encima del campo, o el campo en la barra de herramientas.
- Las categorías como fichas de color, para que no parezcan álbumes.
- Fichas más pequeñas para los mejores resultados, y un solo estilo de «Ver todo».

## Letra

**Siguiente**

- Comprobar que la letra sincronizada va a tiempo con el sonido. No se ha juzgado de oído.
- Letra a ventana completa: añadir el volumen, el cambio entre letra y cola, los favoritos y el minirreproductor, y no dejar solo
  el botón de cerrar.
- Desactivar el botón de la letra cuando la canción no tiene.

**Más adelante**

- Enseñar la traducción y la pronunciación cuando Apple las da.
- Leer mejor en el panel lateral, con menos desenfoque en las líneas que no suenan.
- Un fondo a ventana completa más cercano a los colores de la carátula, sin perder contraste.
- Comprobar los idiomas que se escriben de derecha a izquierda y las canciones con más de dos cantantes.

## Videoclips

**Siguiente**

- Comprobar la reproducción, los saltos y la ventana de vídeo con más vídeos y cuentas.

**Más adelante**

- Las órdenes de biblioteca para vídeos (ver [Biblioteca](#biblioteca)).
- Imagen en imagen y AirPlay en los videoclips.

**No previsto**

- **Canciones y vídeos en la misma cola.** MusicKit no tiene vídeo en el Mac, así que los vídeos usan otro reproductor.
- **Elegir más calidad de la que Apple manda.** Algunos vídeos solo llegan a 640 × 360.

## Descargas y sin conexión

Todavía no hay código de esto. La investigación está en [docs/DESCARGAS.md](docs/DESCARGAS.md).

**Siguiente**

- Una prueba que decide el camino: si Presto puede reproducir, sin red, canciones que descargaste con Música. Necesita un pequeño
  modo de prueba que aún no existe, y hay que pasarla a mano, con la red cortada.
- Comprobar qué enseña la app cuando arranca sin red.

**Más adelante**

- Si la prueba sale bien: una marca «Descargado», un filtro y un modo sin conexión con sonido. Descargar se seguiría haciendo en
  Música.
- Si sale mal: un modo sin conexión para recorrer tu biblioteca, las carátulas y las letras guardadas, con un aviso claro.

**No previsto**

- **Un botón de descargar en Presto.** MusicKit no ofrece descargas a otras apps, el acuerdo de desarrolladores no las permite y
  extraer el audio protegido queda descartado.

## Accesibilidad

Hay etiquetas, control con el teclado, tamaño de texto ajustable y Reducir movimiento. Estos son los principales huecos que se
conocen.

**Siguiente**

- Con la letra a ventana completa, que el teclado y VoiceOver no lleguen a lo que hay detrás.
- Las acciones de VoiceOver que faltan en las filas: añadir a la biblioteca, añadir a una playlist, eliminar y compartir.
- Anunciar lo que cambia: la fila elegida al moverse con las flechas, los resultados de la búsqueda, las páginas que terminan de
  cargar y las órdenes de la cola.
- Que se vea dónde está el foco del teclado en listas y resultados.
- Reordenar la cola con el teclado.
- Respetar Reducir movimiento en la cola.
- Que el tabulador no caiga en lo oculto de Buscar.
- Poder mostrar los controles del minirreproductor solo con el teclado.
- Más contraste en el texto sobre carátulas y fotos, y en la letra a ventana completa con carátulas claras.
- Comprobar con VoiceOver de viva voz, y con Aumentar contraste, Reducir transparencia y la navegación con teclado activados. En
  particular, comprobar si Espacio pausa la música cuando debería pulsar el botón enfocado.

**Más adelante**

- Con el texto grande, dejar que los títulos usen dos líneas y poder leer las descripciones largas sin ratón.
- Decir el álbum y el número de pista en las filas, y que una entrada de la cola ya ha sonado.
- Colores de selección legibles con cualquier color de énfasis, y una estrella de favorito más grande.
- Que los iconos de la barra lateral y del reproductor crezcan con el texto.

## Rendimiento y estabilidad

Las cifras actuales están en el [README](README.es.md#rendimiento).

**Siguiente**

- Gastar menos procesador con la app en reposo. En Inicio casi todo es reproducir las carátulas animadas; una opción es pararlas
  tras un rato sin actividad.
- Volver a medir con la interfaz actual y con la pantalla encendida.
- Enseñar antes Inicio al abrir: 446 ms, con un objetivo de 400.
- Volver antes a una página ya visitada: 73 ms, con un objetivo de 50.
- Compararse con Música. Hasta entonces, Presto no dice que sea más rápido.
- Evitar un cierre poco frecuente que puede ocurrir al retirar una lista de la ventana, visto una vez en la app de pruebas.

**Más adelante**

- Abaratar en procesador las animaciones, como la de la letra sincronizada.
- Medir el gasto de batería de las carátulas animadas.
- Responder antes a la primera letra que se escribe en Buscar.

## Interfaz, menús y ventanas

**En curso**

- Una primera ejecución que explique qué está pasando: permiso, cuenta, red y suscripción.
- Menús y atajos de teclado más parecidos a los de Música, con menú en el Dock.

**Siguiente**

- Arreglar las ventanas pequeñas con la cola o la letra abiertas, donde los títulos se quedan en unas letras.
- Que el botón «…» de cada canción se encuentre mejor.
- Comprobar a mano los menús y los atajos, con la app delante.

**Más adelante**

- Compartir, buscar y ordenar en la barra de herramientas.
- Que la barra del reproductor no tape los paneles de la cola y la letra.
- Un tinte más vivo en álbumes y playlists en modo claro, una cabecera de artista más alta y tarjetas de Inicio con más información.
- Volver a abrir en la sección en la que estabas.
- Un control del tamaño del texto más sencillo en Ajustes.
- Separar por discos los álbumes que tienen varios, y marcar el contenido explícito junto al título del álbum.
- Minirreproductor: un fondo que siga a la carátula, búsqueda, más órdenes sobre la canción y cambiar de tamaño con la
  ilustración grande.

## Distribución y seguridad

**En curso**

- Dejar los modos de prueba automáticos fuera de la app que se publica.
- Endurecer la app que se publica (runtime reforzado, y más cuidado con el token de la cuenta y con la vista web de los vídeos).
- Que cerrar la sesión borre también tu emisora personal y las letras guardadas.
- Una vía privada para avisar de fallos de seguridad.

**Siguiente**

- Compilar y pasar las pruebas automáticamente en GitHub.
- Comprobar macOS 26. Es la versión mínima, pero Presto solo se ha ejecutado en macOS 27.3. Los avisos son muy bienvenidos.

**Más adelante**

- Avisar de que hay una versión nueva. Hoy se descarga a mano, y macOS pide autorizar cada versión nueva otra vez.
- Averiguar si Presto se puede compilar y usar en un Mac con Intel. Hoy solo se admite Apple silicon.

**No previsto**

- **Notarización y un token de desarrollador oficial**, salvo que el proyecto llegue a tener una cuenta de Apple Developer de pago.
- **Otras plataformas.** Presto es una app de Mac hecha con las bibliotecas de Apple; ser multiplataforma se descartó desde el
  principio.

## Para quien quiera contribuir

Trabajo que no se ve al usar la app, pero que facilita lo demás. Lee antes [CONTRIBUTING.md](CONTRIBUTING.md).

**Siguiente**

- Pruebas que no dependan del reloj real, para que un Mac ocupado no las haga fallar.
- Que la prueba automática de la interfaz diga lo que se ha saltado, en vez de decir que todo ha ido bien.

**Más adelante**

- Juntar las reglas y ayudas de prueba que están escritas más de una vez, y quitar el código que no se usa.

## Cómo proponer algo

No hace falta saber programar, y puedes escribir en español o en inglés. Mira antes las
[incidencias abiertas](../../issues) y usa una de las dos plantillas:

- [**Sugerencia**](../../issues/new?template=suggestion.md): ideas, mejoras y comparaciones con Música. Cuenta qué te gustaría
  poder hacer y cómo lo resuelves hoy.
- [**Fallo**](../../issues/new?template=bug.md): algo no funciona. Incluye los pasos y tus versiones de Presto y macOS.

No pegues nunca tokens, cabeceras de peticiones ni registros de red. Si quieres ayudar con algo de esta página, abre una
incidencia diciendo con qué, para que dos personas no hagan lo mismo.
