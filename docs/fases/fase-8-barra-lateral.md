# Fase 8: barra lateral

La barra lateral tiene las secciones de la de Música, en su orden y con sus iconos, y cada sección nueva
tiene ruta y página. Todo es de solo lectura: solo se hacen peticiones GET.

## Qué hay y de dónde sale

| Fila | Icono | Página | Origen |
| --- | --- | --- | --- |
| Fijados | `pin` | Rejilla; la fila se despliega | `/v1/me/library/pins`, en el orden de la respuesta |
| Vídeos musicales | `music.note.tv` | Rejilla apaisada, 16:9 | `/v1/me/library/music-videos`, con la carátula del catálogo |
| Hecho para ti | `person.crop.square` | Rejilla | `/v1/me/library/playlists?filter[featured]=made-for-you` |
| Todas las playlists | `square.grid.3x3` | Rejilla | SQLite; si aún no hay biblioteca local, `/v1/me/library/playlists` |
| Canciones favoritas | `star.square` | La de la playlist | La playlist con la etiqueta `favorited` (`extend[library-playlists]=tags`) |
| Playlists | Miniatura, o `music.note.list` si no hay carátula | La de siempre | SQLite |
| Cuenta, abajo | Foto, iniciales o `person.crop.circle.fill` | Abre los Ajustes de la app (`openSettings`) | `/v1/me/social/profile` |

Los nombres en español son los que usa Música («Fijados», «Vídeos musicales», «Hecho para ti»…).

Detalles que no se ven a simple vista:

- Un fijado y su playlist abren la misma página, pero solo se marca la fila pulsada (`SidebarItem`).
- La barra lateral se pinta entera en el primer fotograma con lo guardado (`cachedSidebar`). Lo nuevo se
  pide después del primer contenido y solo si ha caducado: fijados, 2 minutos; favoritas y cuenta, 24 horas.
  Son tres peticiones. La sincronización da una vuelta cada 5 minutos, así que los fijados se piden en todas.
  La que busca la favorita trae las etiquetas de 100 en 100 playlists: con más de 100 son varias peticiones.
- Si una falla, se espera antes de repetirla: un cuarto de hora la primera vez y una hora las siguientes (los fijados,
  siempre un cuarto de hora). Solo cuenta si Apple ha contestado: no haber conexión, o que el sistema no dé el token, no
  es un fallo, y se pide en la vuelta siguiente.
- La fila de la cuenta está mientras haya sesión, que es mientras se sepa la tienda de la cuenta. Si Apple no da el
  nombre, se lee «Cuenta» y el avatar es un símbolo.
- Si el fijado marcado se quita en otro dispositivo, se marca su playlist. Un álbum, un artista o una canción no tienen
  otra fila: se marca «Fijados». Una carpeta deja de estar marcada en cuanto se cambia de página.
- «Hecho para ti» solo enseña lo que está en la biblioteca. Las mezclas semanales que no se han añadido
  siguen en Inicio.

## Cerrar la sesión y cambiar de cuenta

Nadie puede ver nada de la cuenta de otra persona. Todas las peticiones piden el token en `WatchedUserTokens`, y ahí
es donde se nota que la sesión se ha cerrado o que el token es otro.

| Qué pasa | Cuándo se nota | Qué se olvida |
| --- | --- | --- |
| Sesión cerrada, o permiso retirado | Con la primera petición que no consigue token porque no hay sesión | Tienda, respuestas de `/v1/me/`, nombre, fijados, favorita, biblioteca local, páginas montadas, historial, lo escrito y encontrado en Buscar, e imágenes guardadas |
| Otra cuenta | Al llegar un token distinto se comprueba en el acto, y siempre al arrancar | Lo mismo. La tienda se vuelve a preguntar |
| Cuenta sin emisora personal: no se sabe si es otra | En los mismos momentos | Todo menos la biblioteca local |
| El sistema no da el token por otro motivo | | Nada |

- El orden es: respuestas guardadas, biblioteca, y lo que hay en memoria y en pantalla. No se espera a la red hasta el
  final. Si la app se cierra a mitad de un cambio de cuenta, al abrirla se empieza otra vez.
- Una respuesta de la cuenta anterior que llega tarde se cancela. Si aun así llega, no se puede guardar: cada carga coge
  un `ResponseCache.Ticket` al empezar, y deja de valer cuando se borra su clave.
- Lo de Buscar y las imágenes faltaba, y se arregló tras la verificación independiente. Lo primero, en
  `trabajo/fase-8-arreglos-verificacion-2`. La caché de imágenes, en memoria y en disco, arreglado en la rama
  `trabajo/fase-8-arreglos-verificacion`.
- La ventana empieza de cero en la misma sección, o en Inicio si la sección era una playlist, porque una página abierta
  conserva lo que se ve hasta que llega algo nuevo.
- Al volver la sesión, la sincronización lo nota en 30 segundos como mucho, y en esa vuelta se pide todo.

## Componentes del sistema

Usados: `List` con `.listStyle(.sidebar)`, `Section`, `DisclosureGroup`, `Label`, SF Symbols,
`safeAreaBar(edge: .bottom)` para la cuenta (con `scrollEdgeEffectStyle(.hard)`: con el borde suave se leía la fila de detrás), `@AppStorage` para
recordar si Fijados está desplegado y `PersonNameComponents` para las iniciales.

Propios:

- El círculo con las iniciales: SwiftUI no tiene un avatar. Es un `Text` sobre un `Color.gradient`.
- Las miniaturas y las tarjetas son `ArtworkView` y `MediaCardView`, que ya existían.

### AppKit que queda en mi pieza

| Dónde | Usos | Motivo |
| --- | --- | --- |
| Barra lateral y páginas nuevas | 0 | Todo es SwiftUI |
| `UIPreview/SidebarSelfTest.swift` | 1 archivo | Es una prueba: lee la `NSTableView` que `List` crea por debajo. No va en la app |

## Accesibilidad

La barra lateral es una `List` normal: por debajo es un `NSOutlineView`, y de ahí vienen el teclado, la
jerarquía y el estado de los grupos.

| Qué | Cómo queda |
| --- | --- |
| Filas | Un solo elemento con su nombre. Iconos y miniaturas son decorativos y no se leen |
| «Biblioteca» y «Playlists» | Cabeceras. El sistema también daba por cabecera Fijados y las carpetas; se les ha quitado |
| Fijados y carpetas | Flecha derecha despliega, izquierda pliega, y el sistema anuncia el estado. Las carpetas ahora se pueden marcar: antes las flechas se las saltaban |
| Teclear en la lista | Salta a la fila que empieza así (del sistema) |
| Cuenta | Botón. La etiqueta es el nombre, que es lo que se ve (Control por voz), y la pista dice que abre los Ajustes |
| Tarjetas | Un botón con título y autor. Pulsarlo abre; «Reproducir» es una acción suya |
| Vídeos musicales | Un botón con título y artista. Pulsarlo abre el vídeo en su ventana. El que no se puede ver no es botón |
| Botón de reproducir de la tarjeta | Sale también con el foco del teclado, y se llega a él con el tabulador |
| Tamaño de la barra lateral (Ajustes del Sistema) | La lista cambia texto, símbolos y filas. Las miniaturas la siguen: 18, 22 o 26 puntos; el avatar, 6 más |
| Texto | Estilos del sistema (`.body`, `.callout`). La tarjeta crece si el texto crece. Las iniciales van a la medida del círculo |
| «Reducir transparencia» | Material y cristal son los del sistema |
| «Aumentar contraste» | El círculo de las iniciales se oscurece; lo demás son colores semánticos |
| «Diferenciar sin color» | Nada depende solo del color: la fila elegida tiene fondo y negrita |

**Tamaño de texto.** En este macOS (27.3.1), los estilos de texto de SwiftUI no crecen con `dynamicTypeSize`:
`.callout` y `@ScaledMetric` miden lo mismo en `.large` y en `.accessibility3`. No se ha visto qué hace el ajuste de tamaño de
texto de Ajustes del Sistema. Si el sistema los agranda, las tarjetas de las rejillas crecen, pero las filas
horizontales de Inicio tienen el alto fijo (`ShelfView`) y habría que cambiarlas.

**Comprobado** leyendo el árbol de accesibilidad de la propia app, en segundo plano: cabeceras, un elemento por
fila, botón de la cuenta, tarjetas con su acción, vídeos musicales, flechas en Fijados y en una carpeta, y teclear para
saltar.

**Sin comprobar:** VoiceOver de viva voz, Control por voz y Control por botón; el foco del teclado en las
tarjetas y su botón de reproducir (hace falta la app delante); y los ajustes de contraste, transparencia y tamaño de barra
lateral activados de verdad.

## Qué anima cada cosa

| Qué | Animación | Con «Reducir movimiento» |
| --- | --- | --- |
| Desplegar y plegar Fijados y las carpetas | La de `DisclosureGroup` en `List` | La decide el sistema |
| Cambio de selección | La de `List` | La decide el sistema |
| Playlists y fijados que llegan, se van o cambian de sitio | `.animation(.smooth)` sobre las filas de `List` | Sin animación |
| La cuenta, la primera vez que se sabe | Fundido (`.transition(.opacity)`) | El mismo fundido |
| Tarjetas de las rejillas nuevas al pasar el ratón | Lo mismo que el resto de tarjetas: aparece el botón de reproducir, hoy sin animación | Igual |

Al abrir la app no se anima nada: lo guardado ya está puesto. En reposo no hay trabajo por fotograma. Animar el
botón de las tarjetas afecta a toda la app, así que no se ha cambiado solo aquí. En los vídeos musicales,
el botón y la tarjeta entera hacen lo mismo: abrir el vídeo.

## Comprobado

- `swift test`: 817 pruebas en verde (769 antes de empezar).
- Autotest entero, en segundo plano y con datos de mentira: 128 comprobaciones en Debug y 119 en Release, sin
  fallos. Las nueve de diferencia, «en pausa» entre ellas, solo existen en Debug, porque `BodyCount.isEnabled` es
  falso en Release.
- «En pausa», en la letra, falla unas veces sí y otras no: una pasada anterior, en Debug, dio 125 correctas y ese
  fallo. También pasa en la base (2 de 5), así que no es de esta rama.
- La parte de la barra lateral (`PRESTO_SELFTEST_ONLY=sidebar`) cubre las secciones nuevas, los fijados, los cambios
  con el grupo desplegado, el teclado, el árbol de accesibilidad y la cuenta, con y sin nombre.
- Con la app delante y datos de mentira: un clic abre la fila y la lista se queda con el teclado, las flechas cambian de
  página, un clic en el triángulo despliega y pliega Fijados sin cambiar de página, y el tabulador llega a la primera
  tarjeta, que enseña el anillo de foco y su botón, y la barra espaciadora la abre. Hay que abrir UIPreview con `open`, dentro de un
  `.app`: lanzado suelto, el sistema no lo activa y estas pruebas se saltan.
- App real, con la cuenta en modo solo lectura y después de los cambios de la verificación: Fijados,
  Vídeos musicales, Hecho para ti y Todas las playlists enseñan sus datos, con la favorita en su sitio y la cuenta
  abajo. Las respuestas tienen la forma que esperan las pruebas; no ha hecho falta cambiar los datos de ejemplo.

## Cambios tras la verificación

| Qué pasaba | Cómo queda |
| --- | --- |
| Al quitarse en otro dispositivo el fijado marcado, ninguna fila quedaba marcada | Se marca su playlist y, si no es una playlist, «Fijados» |
| Una carpeta seguía marcada al abrir otra página o volver atrás en la misma sección | Se desmarca con cualquier cambio de página |
| Sin nombre en el perfil no había fila, y un fallo se repetía en cada vuelta | Fila «Cuenta», y entre intentos un cuarto de hora y después una hora |
| La cuenta abría la web de Apple | Abre los Ajustes de la app. Decisión del usuario: pantalla propia, solo con lo que Presto puede cambiar |
| Con la sesión cerrada seguían el nombre, los fijados y la biblioteca, también al reabrir la app | Se olvida todo. El texto y los resultados de Buscar y las imágenes guardadas se escaparon aquí y se arreglaron después |
| Las playlists y la página de Fijados de la cuenta anterior podían llegar después del cambio, verse y guardarse | Se cancelan, y la caché no las admite |
| La página abierta y las del historial seguían enseñando lo de la cuenta anterior | La ventana empieza de cero, también en Buscar (esto último, desde los arreglos de la verificación) |
| Una cuenta nueva sin emisora personal heredaba el nombre y los fijados | Se vuelven a pedir |
| Se podían quitar varias conexiones sin que fallara ninguna prueba | Cada conexión, y cada paso de «Cerrar la sesión y cambiar de cuenta», se ha roto a propósito y alguna prueba lo detecta. En la primera ronda de arreglos faltaba la cancelación de las descargas |

## Sin comprobar

- Las animaciones en movimiento. Se han comprobado el estado final y las capturas, no la fluidez.
- «Reducir movimiento» activado: no se han tocado los ajustes del sistema.
- La foto del perfil: la cuenta usada no tiene, así que solo se ha visto con iniciales.
- La ventana de Ajustes: la escena no está en esta rama, se añade en `PrestoScene.swift` al fusionar. Hasta entonces, pulsar la
  cuenta no abre nada. `openSettings()` solo está probado con un doble: se sabe que al pulsar la fila se pide abrirla, no que
  se abra. **Hay que comprobarlo al fusionar.**
- Cerrar la sesión o cambiar de cuenta en un Mac de verdad: todo está probado con una sesión de mentira. En concreto, no
  se sabe cuánto tarda MusicKit en decir que no hay sesión después de cerrarla, ni si antes sigue dando el token viejo.
  Mientras lo dé y Apple lo acepte, para Presto la sesión sigue abierta.
- Artistas y canciones fijados, y carpetas, con datos de Apple: la cuenta usada no tiene ninguno. Solo se han visto
  playlists y un álbum; lo demás está probado con respuestas inventadas.
- Una de las tres capturas de Todas las playlists salió con una playlist abierta. Las otras dos, hechas
  después, salieron bien. Lo más probable es un clic del usuario en la ventana, pero no está demostrado.
- Una de las ocho veces que se abrió la app real para esto, arrancó sin ventana visible y la captura se rindió a los 20 segundos. No se ha
  repetido y no se sabe la causa. Fue la apertura siguiente a cerrar la app con una señal.

## Límites conocidos

- **La biblioteca de una cuenta anterior, si la nueva no tiene emisora personal.** Caso exacto: se usa la app con una cuenta,
  se cambia a otra a la que Apple no le da emisora personal (`ra.u-…`), y en medio la app no ha llegado a ver la sesión
  cerrada. Siguen los álbumes, artistas, canciones y playlists de la primera hasta que la sincronización los sustituye.
  Venía de antes de esta fase. Haría falta otro identificador de la cuenta, por ejemplo el del perfil social, guardado junto
  al de la emisora. Vaciar la biblioteca siempre que no haya emisora obligaría a esas cuentas a leerla entera en cada arranque.
- **Una cuenta sin emisora personal vuelve a pedir lo suyo en cada arranque**, aunque sea la misma.
- **Si la sesión se cierra con la app cerrada**, al abrirla se ve lo guardado hasta que falla la primera petición. Para
  evitarlo habría que esperar a la red antes del primer fotograma.
- **Lo que esté sonando** no se para al cerrar la sesión: es del reproductor.
- **Los vídeos musicales** se abren en su propia ventana, no en la barra ni en la cola: [fase-8-videoclips.md](fase-8-videoclips.md).
  Cuando se escribió este documento no se podían reproducir.
- **Las carpetas no tienen página.** En Música enseñan lo que hay dentro. Aquí marcarlas deja la página que hubiera.
- **Fijar y desfijar** no está: es escritura.
- Apple dice por cada fijado si pulsarlo abre, reproduce o reproduce en aleatorio. Se ignora: en la barra
  lateral siempre se abre.
- **Carátulas subidas por el usuario.** Unas pocas de las playlists de la cuenta usada tienen una dirección firmada y fija, sin
  tamaño que elegir. Algunas dicen caducar a las 24 horas. La biblioteca guarda la dirección y solo la renueva al
  cambiar la playlist o abrirla, así que una carátula que no se haya visto el primer día, o que ya no esté en la
  caché de disco, quedaría como un cuadro de color. No se ha visto pasar: la más antigua que había tenía 10 horas y
  funcionaba. Haría falta que la sincronización renovara esas direcciones una vez al día.
- Esas mismas carátulas se descargan enteras aunque sea para una miniatura: una pesa 16 MB. Como se guardan por su
  dirección, se vuelven a descargar cuando Apple la firma de nuevo. Habría que guardarlas por la dirección sin la firma, en `Artwork/`.
- Si los fijados cambian con el grupo desplegado, AppKit puede escribir en el registro «reentrant operation in
  its NSTableView delegate». No se ha visto ningún efecto en pantalla.

## Pendiente de medir

Nada de esto tiene cifras válidas: la máquina estaba ocupada. Comparar con `376d412`, alternando las dos
versiones, con `PRESTO_MEASURE_DRY=1 Scripts/measure.sh`.

| Cambio | Puede afectar a | Cómo medirlo |
| --- | --- | --- |
| `cachedSidebar` lee SQLite y la caché antes del primer fotograma, y el árbol de playlists se lee dos veces (aquí y al suscribirse) | Arranque | Tiempo hasta el primer contenido |
| Una miniatura por playlist visible | Arranque y memoria | Primer contenido, y memoria en Inicio con todas las miniaturas a la vista |
| Tres peticiones nuevas tras el primer contenido si lo guardado ha caducado, y la de fijados en cada vuelta de 5 minutos | Red y CPU en reposo | Intervalos `sidebar.detail` |
| `safeAreaBar` con filas pasando por detrás | Desplazamiento de la barra lateral | Fotogramas perdidos al desplazarla |
| Más filas, `DisclosureGroup` y `.animation` en la lista | Navegación | Autotest con `PRESTO_SELFTEST_ONLY=nav` |
| Un `@FocusState` por tarjeta que se puede reproducir | Desplazamiento de las rejillas | Autotest, «scroll, rejilla de 800», contra `64ed600` |
| Cuatro páginas nuevas | Memoria tras navegar | Memoria después de abrirlas todas |

## Cómo deshacerlo

Hay un commit por sección, sobre `376d412`. Para quitar una sección basta con borrar su fila en
`SidebarView.swift`. Para quitar solo las animaciones, borrar las dos líneas `.animation(` y la
`.transition(` de ese archivo.
