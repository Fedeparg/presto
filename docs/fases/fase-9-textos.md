# Fase 9 — Los textos en español e inglés, y Ajustes

Rama `trabajo/fase-9-textos`, sobre `556b929`. Probado con `swift test` y con `UIPreview` (datos de mentira, en los dos idiomas). No se ha abierto la app real.

## Resumen

- **Presto usa las palabras de Música.** Se han comparado los dos `Localizable.strings` con los textos en español de la app Música de este Mac (solo lectura). Cambian unos 50.
- **Una cosa, un nombre:** la orden, la pregunta, el aviso y el error de una misma acción usan el mismo verbo.
- **VoiceOver dice las duraciones con palabras** también en el reproductor, el vídeo, la cola y «Obtener información».
- **«Tamaño del texto» es un menú,** en una sección con cabecera.
- **El permiso en español ya estaba** (`8ca712d`): comprobado dentro de la app compilada, sin ver el diálogo.

## Los nombres que cambian

| Antes | Ahora | Por qué |
| --- | --- | --- |
| Vídeos musicales, Vídeo musical | Videoclips, Videoclip | Música no dice «vídeo musical» ni una vez |
| Carátula(s), Carátulas animadas; «Animated Artwork» | Ilustración, Ilustraciones dinámicas; «Moving Artwork» | Como Música, y como ya decía el minirreproductor |
| Quitado de favoritos; No se ha podido quitar la canción | Eliminado de favoritos; … eliminar la canción | El botón ya decía «Eliminar» |
| «Remove “X” from your library?» | «Delete “X” from your library?» | El menú y el botón ya decían «Delete». También en el pie de «Allow Library Changes» |
| No se ha podido cambiar la favorita | No se han podido actualizar los favoritos | Vale también para álbumes, artistas y playlists |
| No suena nada; No se está reproduciendo nada | No se reproduce nada | Eran dos claves; queda una |
| Vaciar | Borrar | Cola |
| Sin letra; Escrita por… | La letra no está disponible; Autoría: … | |
| Explícito; Sonando; Pausar | Contenido explícito; Reproduciendo; Pausa | |
| Subir/Bajar volumen; Volumen al máximo | Aumentar/Reducir volumen; Ajustar volumen al máximo | Los menús de Música |
| Canciones más populares; Mejores resultados | Top canciones; Resultados principales | |
| Canción que suena | Canción actual | En el mismo menú estaba «Ir a la canción actual» |
| Sello, Fecha de adición, Última modificación, Publicación, Clasificación, Copyright | Discográfica, Fecha de inclusión, Fecha de modificación, Fecha de lanzamiento, Calificación del contenido, Derechos de autor | «Obtener información» |
| Sin pérdida de alta resolución | Alta resolución sin pérdida | |
| EN DIRECTO | En directo | Las mayúsculas las pone el distintivo: el texto va también dentro de frases |
| No se puede ver el vídeo | No se puede reproducir este vídeo | |
| Mantener siempre encima | Mantener siempre delante | En Ajustes, lo mismo se decía «delante» |
| No se han podido pedir sugerencias | Las sugerencias no están disponibles | Contaba la petición, no lo que pasa |
| Esta sección llega en una fase posterior | Presto todavía no puede mostrar esta página | Hablaba de las fases del proyecto |
| Aquí todavía no hay nada.; «Nothing here yet.», «No results for “X”» | Aquí todavía no hay nada; «Nothing Here Yet», «No Results for “X”» | Como los demás títulos de pantalla vacía o de error |

**Lo que no cambia, y por qué:**
- «Quitar de la cola»: es lo que dice Música. «Quitar de la selección» tampoco: ahí no se borra nada.
- Las comillas « »: Música usa “ ”, pero Presto usa las españolas en todas partes.
- «Cambiar desde minirreproductor»: Música lo dice así en su menú (en otro sitio dice «Salir del minirreproductor»).
- «Atrás» y «Adelante», y «Playlist a partir de la selección…» con sus puntos: Presto pregunta el nombre.

**Sin referencia en Música:** «Texto» (la cabecera nueva), «Fundido entre canciones» (Música dice solo «Fundido») y «Mantener siempre delante».

## Cifras y duraciones

- **Los millares se separan:** «12,345 songs», «12.345 canciones». En español de España, 1240 va sin punto: es la norma del idioma, y lo hace el sistema.
- **Una sola regla para cifras, fechas, porcentajes y listas** (`TextLocale`, la usan `PrestoUI` y `AppCore`): el idioma de los textos, con la región del usuario si es también su idioma. Con el Mac en inglés y región España, «12.345 songs» en toda la app; en español de México, «12,345 canciones». Con el Mac en otro idioma, la región no cuenta.
- **En los textos con número, `%@` y no `%d`:** `%d` no hace caso de la región cuando se elige aparte del idioma en Ajustes del Sistema.
- **La posición** se lee «1 minuto y 23 segundos de 3 minutos y 45 segundos»; «1:23» parece una hora. Va como formato (`PlayerPositionFormat`, `QueueEntryFormat`): SwiftUI no compone la frase hasta que alguien la lee, y la posición cambia dos veces por segundo.

## Claves repetidas

Fuera `video.back`, `video.forward`, `info.positionOf`, `accessibility.nothingPlaying`, `firstRun.signedOut.title`, `page.station` y `search.artists`, `.albums`, `.songs` y `.music-videos`: ahora usan la del mismo texto. «Skip Ahead 10 Seconds» pasa a ser «Forward 10 Seconds», como en el menú.

Se quedan las que coinciden por casualidad (la columna «Álbum» y el tipo «Álbum») y las que están en los dos módulos (`section.*` y `page.*`), que una prueba obliga a ser iguales.

## Ajustes: el tamaño del texto

Eran cuatro piezas (dos «A», el porcentaje y «Tamaño real»), y al 100 % dos salían apagadas. Ahora hay un menú con los mismos pasos que ⌘+ y ⌘−, del 100 al 200 %.

- **El dibujo del menú es propio; la lista, del sistema** (`Picker` dentro de `Menu`). Con un `Picker` suelto, o con el dibujo normal de `Menu`, la letra no crece: al 200 % decía «200 %» en pequeño (visto en capturas).
- **La ventana mide 40 puntos más** al 100 % (900, o 740 sin el fundido), para que siga cabiendo entera con la cabecera nueva. En una pantalla más baja se desplaza, como antes.

## Pruebas nuevas

En `AppCoreTests/LocalizationTests.swift`, sobre los archivos de los dos idiomas:

| Prueba | Qué impide |
| --- | --- |
| `seUsanLasPalabrasDeMúsica` | Que vuelva un nombre distinto del de Música |
| `loMismoNoSeTraduceDeDosManeras` | Dos traducciones para el mismo texto inglés |
| `eliminarSeDiceIgualDePrincipioAFin` | Mezclar «Quitar» y «Eliminar», o «Remove» y «Delete» en la biblioteca |
| `lasIlustracionesTienenUnSoloNombre`, `losVideoclipsSeLlamanComoEnMúsica` | «Carátula» y «Vídeo musical» |
| `losTítulosDePantallaVaciaOErrorSeEscribenIgual` | Títulos con punto final o, en inglés, sin mayúsculas de título |
| `losMillaresSiguenLaRegiónDelUsuario`, `lasCifrasSiguenLaMismaReglaEnLosDosMódulos` | Que la misma cantidad se escriba de dos maneras |
| `ningúnTextoVaEnMayúsculas` | Mayúsculas escritas en el texto |

En `PrestoUITests/MountedMenuTests.swift`, `elegirUnTamañoDelTextoLoGuarda` monta la lista del menú (`TextSizePicker`) y elige cada paso.

**`swift test`: 1.877 pruebas.** Ninguna pasada entera ha salido limpia con el Mac cargado, y cada vez ha fallado algo distinto. En la primera, tres de `FirstRunGateTests`; en la segunda, `lateAnswersOfThePreviousAccountAreDropped`. Dependen de plazos de reloj, y repetidas aparte pasan.

**Autotest:** `settings`, `firstrun` y `search`, en los dos idiomas y con el código final, sin fallos. Antes de los últimos retoques: `menubar`, `info`, `mini`, `text`, `sidebar` y `video` en los dos idiomas, y `lyrics`, `motion` y `player` en español (`motion` y `player`, a la segunda). `pages` es inestable: de tres pasadas de la revisión, dos tuvieron un fallo, distinto cada vez.

Quien añada un texto y falle una de ellas, que mire primero cómo lo llama Música.

## Sin comprobar

- **El diálogo del permiso en español.** El texto está en la app compilada; verlo exige abrirla en un Mac que no lo haya concedido.
- **Cómo pronuncia VoiceOver** las frases: se ha leído el texto que recibe, no se ha oído.
- **Elegir en el menú del tamaño con el ratón.** Una prueba elige cada paso en la lista montada como menú; abrirlo en la ventana pararía el autotest.
- **Las cifras con otra región, en pantalla.** Se han probado los textos, no una captura.
