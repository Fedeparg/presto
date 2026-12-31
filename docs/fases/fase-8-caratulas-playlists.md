# Fase 8: carátulas que pesaban demasiado o caducaban

Las carátulas que sube el dueño de la cuenta (y los mosaicos de sus playlists) llegan con una dirección fija, sin
tamaño que elegir, y algunas firmadas y con caducidad de 24 horas.

## Lo que pasaba

Peor de lo anotado. No solo se bajaban enteras: se volvían a bajar **cada vez que no estaban en memoria**, aunque
la dirección fuera la misma. Nuke guardaba en disco el original por la dirección, pero con reducción al decodificar lo
busca por la dirección **más el tamaño**, así que nunca lo encontraba. El original ocupaba disco sin usarse.

## Qué se ha hecho

| Qué | Cómo |
| --- | --- |
| Una sola descarga | La imagen se identifica por su dirección sin los parámetros `X-Amz-`, no por la firma del día |
| Disco | Una copia con el lado corto a 1200 px como mucho (JPEG al 85 %, PNG si tiene transparencia). Lo que ya es pequeño se guarda tal cual |
| Memoria | De esa copia se decodifica cada tamaño que se pinta, como antes. El original se baja a un archivo y se proyecta; se reduce de una en una |
| Dirección caducada | Ante un 400, 401, 403, 404 o 410 se pone al día la playlist (lo mismo que al abrirla) y se usa la nueva. Una vez: si la nueva contesta uno de esos estados, no se insiste. Un error pasajero (500, 503, 429) o no haber podido preguntar (sin red) no la dan por perdida |
| Mientras se pregunta | La descarga ya ha terminado y no ocupa sitio: las demás carátulas siguen bajándose. Las preguntas van en su propia cola, seis a la vez |
| La nueva es otra imagen | Se guarda con su propio nombre. Si admite tamaño, se pide al del hueco, como cualquier otra |
| Copia dañada en disco | Cada copia lleva detrás cuántos bytes tiene. Si no cuadra, se tira y se vuelve a bajar |
| Descarga que ya nadie espera | Se cancela. Sigue habiendo seis a la vez como mucho, las de la cola de Nuke |
| Copia ya en disco | Se lee sin esperar turno en esa cola |
| Cerrar sesión | Memoria y disco se borran como antes. Lo que se estuviera bajando ya no se guarda, lo que esperaba turno ni se baja, y pedir después la misma imagen empieza de cero |

Las carátulas que admiten tamaño (casi todas) no cambian. El aspecto tampoco.

**No se quita toda la firma a ciegas.** En los mosaicos de `mzstatic` la ruta es la misma para todos y lo que
distingue a cada uno son sus parámetros: quitar la consulta entera habría mezclado las carátulas de unas playlists con
otras. La forma de las direcciones se miró en respuestas de ejemplo locales, solo los nombres de los parámetros.

**Por qué una copia de 1200 px y no una por tamaño.** Las tarjetas cambian de tamaño con la ventana y el texto: con
una copia por tamaño, cada uno nuevo costaba otra vez los 16 MB. 1200 px cubre lo más grande que se pinta con una de
estas carátulas (520 puntos a densidad 2); un hueco mayor pide la de 2400.

## Cifras

Servidor local, imagen de ruido de 2320 × 2320 (16 154 493 B, el peor caso para comprimir), densidad 2, misma
medida antes y después. Se purga la memoria entre peticiones.

| Petición | Antes: bajado / disco | Después: bajado / disco |
| --- | --- | --- |
| Primera vez, 40 pt (se decodifica 80 × 80) | 16,2 MB / 16,2 MB | 16,2 MB / 1,2 MB |
| La misma dirección otra vez | 16,2 MB / 16,2 MB | 0 / 1,2 MB |
| La misma imagen con otra firma | 16,2 MB / 32,3 MB | 0 / 1,2 MB |
| Cabecera de 270 pt (se decodifica 540 × 540) | 16,2 MB / 32,3 MB | 0 / 1,2 MB |
| Caducada y sin copia, con renovación | cuadro de color (leído en el código) | 7 B del 403 + 16,2 MB |

Los 1,2 MB son de ruido puro; una foto ocupará bastante menos (no medido).

Las pruebas están en `ReducedArtworkTests` y `ArtworkRenewalTests`. `swift test`: 1310
pruebas; con el Mac muy cargado falló una de tiempos, ajena (`theLatePlaylistsOfThePreviousAccountAreNotShown`), que a
solas pasó cinco veces de cinco. El autotest de navegación (`PRESTO_SELFTEST_ONLY=nav`, Release) acaba sin fallos.

## Arreglos tras la revisión

Un revisor independiente encontró esto en la primera versión; cada punto se reprodujo con una prueba antes de
tocar nada.

- `ImageRequest(id:data:)` de Nuke ejecuta el cierre en una `Task` suelta: cancelar la petición no cancelaba la
  descarga. Ahora se le da un publicador de Combine, que sí se cancela.
- Un 503 con la dirección recién renovada la daba por perdida hasta reiniciar.
- Leer la copia de disco pasaba por la cola de descargas. Ahora, si el archivo existe, se salta.
- Tras cerrar la sesión, pedir la misma imagen se unía a la descarga anterior y fallaba con ella. Al probarlo salió
  además que lo que esperaba turno se bajaba **y se guardaba** ya con la sesión cerrada.
- El enganche de la renovación en `AppEnvironment` y el estado HTTP de la descarga real no tenían prueba.
- La búsqueda de la playlist de una carátula caducada leía todas en el hilo principal.

## Arreglos tras la segunda revisión

- Una copia vacía o cortada en disco dejaba la carátula en hueco, también al reabrir la app. `DataCache` no escribe de
  forma atómica y se calla los errores (disco lleno). ImageIO no sirve para detectarlo: da por completa una imagen
  cortada; de ahí el recuento de bytes.
- La renovación se hacía dentro de la descarga: seis caducadas a la vez paraban todas las carátulas.
- Si la dirección nueva admitía tamaño se pedía `{w}x{h}` tal cual, y si era de otra imagen se guardaba con el nombre
  de la vieja.
- Con dos playlists que comparten imagen se renovaba la primera, no la de la dirección caducada.
- Faltaban pruebas de la orientación de las fotos, de la transparencia y de no preguntar con la sesión cerrada; y una
  dependía de una espera de 100 ms.

## Componentes

ImageIO para reducir y `URLSession.download` para bajar; la memoria, la coalescencia y la cola siguen siendo de Nuke. El disco
de estas imágenes lo lleva `ReducedArtworkStore` sobre el mismo `DataCache`, porque Nuke no sabe guardar una vez y
decodificar a varios tamaños.

## Accesibilidad

Nada cambia: las carátulas son decorativas y siguen ocultas a VoiceOver.

## Sin comprobar

- Con la cuenta real ni con la app firmada: nada. Que una firma caducada conteste 403 es lo que hace S3, no algo visto
  aquí. Tampoco que el servidor `store-N.blobstore.apple.com` sea siempre el mismo para una imagen (en las muestras
  sí); si cambiara, se volvería a bajar.
- El autotest y las capturas de `UIPreview` no pasan por este camino: sus datos solo tienen carátulas con tamaño.
- La memoria del proceso: no se ha medido, solo lo que ocupa la imagen decodificada.

## Lo que queda

- Una carátula que falla se queda en hueco hasta que se vuelva a crear su vista (`ArtworkView` no reintenta).
- Las carátulas con tamaño que se estuvieran bajando al cerrar la sesión las lleva Nuke, como antes de este cambio.
- Si Apple reutilizara la ruta para una imagen nueva del usuario, se seguiría viendo la anterior hasta que saliera de
  la caché. No se ha visto que lo haga.
- Solo se renueva la carátula de playlists que estén en la biblioteca.
- Traer por adelantado no renueva: una caducada falla ahí y se renueva al ir a pintarla.
- Los originales enteros que dejó el código anterior siguen en disco hasta que el tope de 300 MB los desaloje.
- Los recortes cuadrados de Apple (`cc`, `AM`) pedidos para un hueco que no es cuadrado siguen llegando más grandes que
  el hueco. Reducirlos obligaría a descomprimirlos por CPU y no compensa.

## Cómo deshacerlo

`git revert` de los commits de código, del más nuevo al más viejo: los de los arreglos, el de la renovación y el de
la copia reducida.
