# Fase 10: todo lo que Presto pide por la red

Rama `trabajo/fase-10-red`. Qué se le pide a Apple, cuánto tarda cada cosa y por qué, y qué se ha hecho para esperar menos.

**Cómo leer las cifras.** Todas son de un solo Mac (macOS 27.3, Wi-Fi), una cuenta y una sola sesión, de enero de 2027. Cada una lleva cuántas veces se midió (`n`), la mediana y el peor caso. **M**: medido. **D**: deducido de otras medidas. Con otra red, otro país u otra hora saldrán otras. «KB» es lo que viaja, comprimido, salvo que se diga otra cosa.

## Para quien no programa

### Desde que pulsas una canción hasta que suena

Ocho clics normales, sin contar el primero de cada sesión. Mediana de **1,24 segundos**, el peor **1,29** (M, n=8):

| Milisegundo | Qué pasa | Dura (mediana / peor) | De quién es |
| --- | --- | --- | --- |
| 0 | Clic. Presto prepara la cola y el sistema para lo que sonaba | 98 / 103 | Presto y macOS |
| 98 | **Se le pide permiso a Apple para esa canción** | **452 / 572** | Servidor de Apple |
| 545 | Se pide el audio y llega el primer trozo | 140 / 273 | Red |
| 700 | El sistema lee el principio y da la canción por lista | 50 / 325 | Red y macOS |
| 780 | El aviso vuelve a Presto, y Presto dice «suena» | 193, suma de dos medianas | Presto y macOS |
| 1.090 | El altavoz arranca | 147 / 157 | macOS |
| 1.240 | **Suena** | | |

Las medianas de cada tramo no suman exactamente la del total: son de clics distintos.

Más de un tercio de la espera es una sola pregunta a un servidor de Apple. Y de esa pregunta casi nada es viaje: la respuesta ocupa 18 KB y baja en menos de 15 ms; el resto es el servidor pensando. Por eso una conexión más rápida no la acorta.

La primera canción de la sesión tarda unos **2,2 segundos** (M, n=4; peor, 2,4). Un segundo entero se va antes de pedir nada, mientras macOS pone en marcha su servicio de audio.

### Al abrir la app

| Página, sin nada guardado | Peticiones antes de ver algo | Apple tarda | Baja |
| --- | --- | --- | --- |
| Inicio, primera vez en la vida | 5, en cuatro pasos: dos del token, tienda, y portada y carpetas a la vez | 2,1 s | 1 MB, casi todo el guion de la web |
| Novedades | 1 | 0,48 s | 50 KB |
| Radio | 3 a la vez | 0,85 s | 42 KB |
| Un álbum | 1 | 0,36 s | 13 KB |
| Un artista | 1 | 0,52 s | 13 KB |

(M, una vez cada una.) A eso se suman las carátulas: 109 en Radio y 131 en Novedades, unos 5 MB, cien veces más que el texto de la página. **Inicio, si ya se abrió alguna vez, no espera a nadie**: se pinta lo guardado y se pregunta después.

### Las carátulas que se bajaban una y otra vez

Álbumes salía casi siempre vacía, y no porque Presto no guardara las carátulas. Las guardaba **por su dirección, y la dirección lleva el tamaño**. Desde que las tarjetas crecen con la ventana, cada ancho pedía otro tamaño: otra dirección, otra descarga y otra copia en el disco de la misma imagen. Con una biblioteca de varios cientos de álbumes, una hora de uso dejó **941 archivos nuevos**, con más de 900 peticiones en un solo minuto (M, n=1).

Ahora cada carátula se pide a uno de tres tamaños, sea cual sea la ventana, y se reduce al pintarla. Y las de la biblioteca se bajan de antemano, cuando nadie está esperando nada. Lo que ya está en el disco tarda esto en estar listo para pintarse:

| Carátulas a la vez | La mitad, en | La última, en |
| --- | --- | --- |
| Una pantalla, 30 | 22 y 50 ms | 36 y 56 ms |
| Una biblioteca entera, cerca de 800 | 558 ms | 1,08 s |

(M, dos pasadas con 30 y una con cerca de 800, con imágenes de prueba de 167 KB, la versión de desarrollo y el Mac muy cargado. No incluye lo que tarda la página en montar las tarjetas.) Por la red, 62 ms de mediana **cada una**, de seis en seis como mucho.

### Lo más curioso

1. **El servidor tarda lo mismo te pongas como te pongas.** Pedir una cosa o cuatro a la vez da igual: cada respuesta tarda lo mismo. Canciones de la biblioteca, 791 ms de una en una y 815 de cuatro en cuatro (M, n=3 y n=16). Lo que se pierde, se pierde pidiendo en fila.
2. **Saber si una canción es favorita cuesta 250 ms y la respuesta ocupa 11 bytes** cuando no lo es (M, n=4).
3. **La biblioteca es lo más lento de Apple Music.** Una página de cien álbumes propios tarda 1,6 segundos; la ficha completa de un álbum de la tienda, 0,36 (M, n=8 y n=1). Por eso Presto la lee una vez y la tiene en el Mac: así abre en milisegundos.
4. **El audio va a saltos según la red, no según la canción.** Al principio de la sesión el primer trozo llegaba en 16–50 ms y una canción entera en menos de un segundo. Dos horas después, con el mismo Wi-Fi más flojo, 130–860 ms y entre 2 y 7 segundos (M).

## Qué se ha hecho

| Mejora | Antes | Después | Commit |
| --- | --- | --- | --- |
| **Cada carátula se baja a uno de tres tamaños y vale para cualquier hueco.** Si en el disco hay otra más pequeña, se ve esa mientras llega la buena. Leer del disco no espera turno detrás de las descargas | Una descarga por cada tamaño de tarjeta: 941 archivos nuevos en una hora (M, n=1) | Ninguna si en el disco hay una copia que cubra el hueco (prueba con cinco tamaños) | `7a2143a9` |
| **Las carátulas de álbumes, playlists y artistas de la biblioteca se bajan de antemano y no se desalojan** | Se bajaban al llegar a ellas, y lo visto en el catálogo podía echarlas | Ninguna petición con la biblioteca ya bajada (prueba con cuatro tamaños). En la app de verdad, sin medir | `c36d0deb` |
| **La primera página se pide antes de que haya ventana.** Apple contesta mientras macOS la monta. Sin sesión conocida no se pide nada | La petición salía a los 482–530 ms de arrancar (M, n=4) | Sin medir | `eb0809af` |
| **La petición de una página sale antes de pintar la página vacía.** Antes esperaba a que el hilo principal acabara | Entre abrir la página y pedirla, 192–214 ms en el arranque (M, n=4); en un clic normal, sin medir | Sin medir. Una prueba comprueba que sale con el hilo principal parado | `ec1d007f` |
| **Las valoraciones se piden a la vez.** La estrella de un álbum o de un artista esperaba a las de sus canciones | Dos peticiones en fila: 611 y 523 ms (M, n=2) | Lo que tarde una, unos 250 ms (D) | `cda5c693` |
| **El token de la app que aún vale se usa mientras llega el nuevo.** En su último día, una petición por hora esperaba a la descarga | 625 ms más (M, n=1) | 0 (D, con prueba) | `bd4e9475` |
| **Las carátulas animadas de álbumes y playlists se preguntan a la vez** | Una petición detrás de otra | Una espera menos cuando hay de las dos (D, con prueba) | `a89b8ec2` |

## Qué más se puede hacer

Ordenado por lo que gana quien escucha.

| Mejora | Ahorro | Riesgo | Coste |
| --- | --- | --- | --- |
| *(En marcha, en la rama del motor.)* Preparar la canción al pasar el ratón también en las filas que hoy no lo hacen. El permiso es lo más caro del clic y solo se puede adelantar así | hasta 450 ms por clic | Medio: cada preparación es un permiso pedido a Apple, y solo cabe una a la vez. Es del motor | Medio |
| *(En marcha, en la rama del motor.)* Arrancar el servicio de audio al abrir la app, sin cargar nada | hasta 1 s, solo en la primera canción | Medio: hay que ver si se puede sin tocar lo que suena en otra app | Medio |
| Mandar «suena» mientras carga, para ahorrarse el viaje de vuelta | 50–150 ms por clic | Medio: es del motor, y hoy se hace en tres pasos por una buena razón ([fase-10-paron.md](fase-10-paron.md)) | Medio |
| Adelantar también las carátulas de las canciones cuyo álbum no está en la biblioteca | Canciones sin huecos la primera vez: unas 2.300 imágenes y 23 MB (D) | Bajo | Bajo |
| Bajar más de seis carátulas a la vez, con las que se ven por delante | Sin medir. La mitad de las 131 de Novedades tarda 1,6 s, pero casi todas están fuera de la pantalla | Bajo si no le quita sitio a la página. Con las estanterías montando solo las filas a la vista se pedirán bastantes menos | Bajo |
| Pedir la letra de la canción siguiente con el panel abierto | 250 ms en cada cambio de canción | Bajo. Una petición más por canción, solo con el panel a la vista | Bajo |
| Leer la biblioteca la primera vez con ocho peticiones a la vez en vez de cuatro | unos 15 s de 31, una vez en la vida (D) | Medio: más cerca del límite de Apple, que corta con un 429 | Bajo |
| Guardar durante 40 minutos la portada, que es lo que Apple dice que vale, en lugar de 5 | 1,2 s de red, invisible | Cambia cuándo se ven las novedades de Inicio | Bajo |
| Abrir la conexión al volver a Presto tras un rato | 30–70 ms en el primer clic | Ninguno, pero casi siempre la abre antes el ratón al pasar por encima | Bajo |
| Pedir a la vez las páginas de una playlist muy larga | nada en lo que se ve; antes la lista entera | Bajo | Medio |
| Quitar la petición repetida de la carpeta de playlists y de la pista de la cuenta en el primer arranque | 2 peticiones, invisible | Bajo | Bajo |

**Lo que no merece la pena.** Preguntar «¿ha cambiado?» con `ETag`: Apple tarda lo mismo en decir que no que en mandarlo entero (ya medido en la [fase 4](fase-4-catalogo.md)). Y HTTP/3 y la compresión ya están: todas las respuestas de la API y las carátulas llegan por HTTP/3, y todo lo que pasa de 1 KB, comprimido.

## Las fichas

«Espera» es lo que pasa entre que sale la petición y llega el primer byte: lo que piensa el servidor más un viaje. En todas las de la API:

- **Servidor** `amp-api.music.apple.com`, HTTP/3, conexión compartida. Abrirla cuesta 29–71 ms y solo lo paga la primera de la sesión (M, n=6).
- **Cola nuestra:** 0–3 ms. `RateLimitGate` no ha frenado nada: ni un 429 en toda la sesión.
- **DNS:** menos de 5 ms. **Descargar:** 0–16 ms.
- **Decodificar** fuera del hilo principal: 1–9 ms en una página. **Guardar:** 3 ms de mediana, 26 el peor.
- Todas traen `ETag`. Presto no usa la caché de `URLSession`: guarda él las respuestas, comprimidas, en su base de datos.

### Páginas

| Petición | Cuándo | n | Total med / peor | Espera | Baja (descomprimido) | Apple deja guardarla | Presto la da por buena | Bloquea |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Portada de Inicio | Al abrir Inicio | 1 | 1.172 | 1.164 | 46 KB (202) | ~38 min | 5 min | Solo la primera vez |
| Novedades | Al abrirla | 1 | 481 | 418 | 50 KB (230) | 1 min | 1 h | Sí, sin caché |
| Radio: página | Al abrirla | 1 | 854 | 806 | 35 KB (191) | 1 min | 10 min | Sí, sin caché |
| Radio: escuchadas hace poco | Con la página | 1 | 430 | 403 | 6 KB (28) | No | 10 min | No |
| Radio: emisora personal | Con la página | 1 | 843 | 826 | 0,5 KB (1) | 1 min | 10 min | No |
| Álbum del catálogo | Al abrirlo o pasar el ratón | 1 | 364 | 275 | 13 KB (55) | 1 min | 1 h | Sí, sin caché |
| Artista | Igual | 1 | 519 | 436 | 13 KB (103) | 1 min | 1 h | Sí, sin caché |
| Playlist del catálogo | Igual | 1 | 301 | 299 | 18 KB (84) | 1 min | 1 h | Sí, sin caché |
| «Ver todo», salas y curadores | Al abrirlos | | sin medir | | | | 1 h; los de Inicio, 5 min | Sí, sin caché |
| Resultados de búsqueda | Al pulsar Intro | 1 | 261 (fase 4) | | 30 KB descomprimido | | 15 min | Sí |
| Categorías de búsqueda | Al abrir Buscar | | sin medir | | 181 KB descomprimido | | 24 h | Sí, sin caché |
| Sugerencias | 80 ms después de la última tecla | 1 | 185 (fase 4) | | 5 KB descomprimido | | La sesión | No: la biblioteca sale al instante |
| Conciertos de Inicio | Con la portada, si se sabe la zona | | ~1 s (fase 10) | | | | 5 min | No: su fila reserva el sitio |
| Ficha de un concierto | Al abrirla | | sin medir | | | | 1 h | Sí |

**Campos.** Inicio, Novedades, Radio, las fichas del catálogo y la búsqueda ya piden una lista corta de campos (`FieldSet`), y la sincronización deja fuera lo que no guarda. No se ha comprobado campo a campo si aún sobra alguno. Las canciones de la biblioteca se piden enteras.

### Lo de la cuenta

| Petición | Cuándo | n | Total med / peor | Baja (descomprimido) | Presto la da por buena | Bloquea |
| --- | --- | --- | --- | --- | --- | --- |
| Tienda e idioma | La primera vez; luego, una por arranque | 6 | 218 / 271 | 0,2 KB | Siempre, y se comprueba | Solo la primera vez en la vida |
| Pista de identidad: la emisora personal | Una por arranque | 6 | 333 / 854 | 5 KB (26) | | No |
| Nombre y foto | Una al día | 1 | 311 | 0,1 KB | 24 h | No |
| Fijados | Cada 2 min, si se mira | 2 | 573 / 611 | 1,2 KB (3) | 2 min | No |
| Carpetas de playlists | En cada vuelta | 7 | 652 / 736 | 6 KB (23) | 2 min | No |
| ¿Es favorita? | Por lo que se ve, en lotes de 300 | 4 | 247 / 250 | 11 bytes sin favoritos | Un rato, en memoria | No: la estrella aparece después |

El token de usuario lo da el sistema en 10–23 ms la primera vez y en cero después (M, n=170). El de la app sale de la web de Apple Music: la página y su guion, cerca de 1 MB, 625–780 ms, y vale semanas.

### La biblioteca

Las cabeceras de todas dicen `no-cache, no-store`: no hay caché HTTP que valga.

| Petición | Cuándo | n | Total med / peor | Baja (descomprimido) |
| --- | --- | --- | --- | --- |
| Página de 100 álbumes, con su ficha del catálogo | Primera lectura | 8 | 1.593 / 1.912 | 33 KB (140) |
| Página de canciones | Primera lectura | 31 | 836 / 1.359 | 10 KB (113) |
| Página de artistas | Primera lectura | 5 | 418 / 449 | 11 KB (67) |
| Playlist | Primera lectura y si cambia | 30 | 510 / 758 | 27 KB (200) |
| Canciones de una playlist, por páginas | Detrás de la anterior | 49 | 452 / 683 | 8 KB (67) |
| ¿Hay álbumes nuevos? ¿Y canciones? | Cada 5 min con la app abierta | 10 | 433 / 707 | 0,5 KB |
| Lista de playlists | Cada 5 min | 7 | 643 / 915 | 3 KB (12) |

La primera lectura entera: 31 s para varios miles de canciones, sin molestar (M, n=1). Una vuelta sin novedades: seis peticiones pequeñas en cadena, 2,1–2,8 s, y nadie las espera (M, n=5).

### Escrituras

No se ha escrito nada para este documento. De la [sonda de la API](../API-SIN-DOCUMENTAR.md), con una cuenta real: marcar o quitar favorito 0,2 s, añadir 0,7, quitar 0,4, crear una playlist 0,4, mover una carpeta 0,3–1,6. **No bloquean nunca**: la pantalla cambia al pulsar y la red va por detrás.

### Letra, créditos y emisoras

| Petición | Cuándo | Total | Baja | Presto la da por buena |
| --- | --- | --- | --- | --- |
| Letra por sílabas | Al abrir el panel y en cada canción con él abierto | 246–272 ms (fase 5, n=5) | 2–22 KB | 90 días; «no tiene», 7 |
| Número de catálogo de una canción propia | Antes de la letra, si la biblioteca no lo sabe | sin medir | | 7 días |
| Créditos | Al abrir la información | 0,2 s | | 24 h |
| Emisora de una canción o de un artista | Al pedirla, o al sonar la última de la cola | 0,2 s | | No se guarda |

### Imágenes

Servidor `is1-ssl.mzstatic.com`, HTTP/3. Apple las da por buenas 160–190 días, y Presto no las da por caducadas: si una cambia, cambia su dirección.

**Qué se pide.** El menor de 160, 640 o 1.280 píxeles que cubra el hueco; la foto de un artista a lo ancho, de 640 en 640. Nunca más que el original. Las que sube el usuario no admiten tamaño: se guardan reducidas a 1.200.

| Lado | Media | Mediana | |
| --- | --- | --- | --- |
| 160 | 10 KB | 10 KB | Filas |
| 640 | 105 KB | 97 KB | Tarjetas de hasta 320 puntos |
| 800 | 159 KB | 150 KB | Descartado: la mitad más de disco por cubrir ventanas de más de 2.100 puntos |
| 1.280 | 373 KB | 364 KB | Tarjetas altas y ventanas muy anchas |

(M, n=24 álbumes, los mismos en cada tamaño.)

**Dónde se guardan.** Las de la biblioteca, en una carpeta sin tope: unos 80 MB para cerca de 800 álbumes y unos 130 con playlists y artistas (D). Las demás, en otra de 300 MB, de la que se van las menos usadas. Al cerrar la sesión se borran las dos. De antemano se bajan de cuatro en cuatro, con la prioridad más baja, y nunca con «Modo de datos reducidos» ni con la conexión compartida de un móvil.

Los tiempos de esta tabla son de antes del cambio, con el tamaño ajustado a cada hueco:

| Imagen | n | Total med / peor | Espera | Pesa |
| --- | --- | --- | --- | --- |
| Carátula de tarjeta, 360×360 | 386 | 62 / 1.465 | 54 | 36 KB |
| Grande, 520×520 | 15 | 54 / 778 | 49 | 53 KB |
| Tarjeta alta, 521×694 | 3 | 931 / 1.849 | 927 | 61 KB |
| Miniatura, 80×80 | 23 | 67 / 164 | 66 | 4 KB |
| Cabecera de artista, 1600×720 y 2080×520 | 2 | 1.288 y 656 | 1.271 y 603 | 164 y 66 KB |

Los picos de un segundo son imágenes que el servidor cercano no tenía y ha ido a buscar: la espera es de Apple, no de la red. **Animadas:** se pregunta por ellas en lotes de hasta 100, juntando 50 ms de peticiones, y cada vídeo pesa unos 0,4 MB ([fase 8](fase-8-caratulas-animadas.md)); aquí no se ha medido el tiempo.

### Videoclips

Van por el reproductor web de Apple, dentro de una vista web: su guion, el permiso y el vídeo los pide WebKit y no salen en este registro. Lo que pide Presto es, como mucho, el número de catálogo del vídeo. Sin medir aquí.

### El servicio de audio de macOS

No son peticiones de Presto: las hace el sistema cuando Presto le dice qué tocar. Presto solo decide cuándo. Del registro del sistema, 11 sesiones en menos de tres horas (M).

| Petición | n | Total med / p90 / peor | Baja | Bloquea |
| --- | --- | --- | --- | --- |
| **Permiso de la canción** | 111 | 423 / 554 / 876 | 18 KB (41) | **Sí** |
| Renovación del permiso, ya sonando | 108 | 326 / 449 / 1.026 | 5 KB (6) | No |
| Datos de la cola | 51 | 273 / 446 / 710 | 3 KB | No |
| Avisos de reproducción para el historial | 236 | 224 / 361 / 706 | | No |
| Certificado | 11 | 0–1, de caché | | No |
| Audio, primer byte, red buena | | 16–50 con conexión abierta; 66–117 con nueva | 6–10 MB por canción | Sí |
| Audio, primer byte, red floja | | 130–860 | Igual | Sí |

**El permiso.**
- Casi todo es espera al servidor: 399 ms de mediana de los 412 con la conexión abierta (n=100).
- **No depende de la conexión.** Con una nueva la espera es la misma, 378 ms, y se le suman 28–197 de abrirla, solo en la primera de la sesión. Tampoco de cuánto lleve parada.
- **Cambia con la hora:** 319–364 ms de mediana en la primera hora; 413–420 dos horas después. Son dos tramos del mismo día: no dice cuál es la hora buena.
- **Solo se adelanta preparando la canción**, que es lo que hace Presto al pasar el ratón. La conexión es de otro proceso y Presto no puede abrirla antes.
- El de la canción **siguiente** lo pide el sistema 1,3–1,9 s después del clic. Quien pulsa «siguiente» antes de eso lo paga entero.

**Por qué el audio tarda unas veces 60 ms y otras 700.** Por la red de cada momento y por tener que abrir otra conexión. Al principio bajaba a unos 80–110 Mb/s, acababa antes del segundo y la conexión quedaba libre para la siguiente. Dos horas después bajaba a 5–35 Mb/s: la anterior seguía ocupada, había que abrir otra (100–550 ms), y el propio sistema apuntaba una calidad de enlace «moderada». **Dos versiones del motor medidas a horas distintas no se pueden comparar**: la red sola explica diferencias de 600 ms. Eso no demuestra que el motor tarde lo mismo, solo que esas medidas no lo dicen.

## Cómo se ha medido

- **Presto:** `PRESTO_NETWORK_LOG=/ruta.jsonl` deja una línea por petición con sus fases (`URLSessionTaskMetrics`) entre las medidas de la app. Solo la forma de la ruta: ni parámetros, ni identificadores, ni cabeceras de ida. No existe en la versión de publicación.
- **El servicio de audio:** el registro de red de macOS, que da tiempos y tamaños.
- **Sin reproducir nada ni escribir en la cuenta.** Las cifras del audio salen de pruebas de otras ramas.

**Lo que no se ha podido medir:** lo que ganan en la app de verdad las mejoras que dicen «sin medir», porque el Mac estaba en uso; si la misma canción vuelve a pedir permiso en la misma sesión, si cambia de una canción a otra, los videoclips, y lo que pone «sin medir» en las tablas. Las páginas se han medido una vez cada una: valen como orden de magnitud.
