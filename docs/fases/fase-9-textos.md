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
| «Remove “X” from your library?» | «Delete “X” from your library?» | El menú y el botón ya decían «Delete» |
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

**Lo que no cambia, y por qué:**
- «Quitar de la cola»: es lo que dice Música. «Quitar de la selección» tampoco: ahí no se borra nada.
- Las comillas « »: Música usa “ ”, pero Presto usa las españolas en todas partes.
- «Cambiar desde minirreproductor»: Música lo dice así en su menú (en otro sitio dice «Salir del minirreproductor»).
- «Atrás» y «Adelante», y «Playlist a partir de la selección…» con sus puntos: Presto pregunta el nombre.

**Sin referencia en Música:** «Texto» (la cabecera nueva), «Fundido entre canciones» (Música dice solo «Fundido») y «Mantener siempre delante».

## Cifras y duraciones

- **Los millares se separan:** «1,240 songs», «12.345 canciones». En español, 1240 va sin punto: es la norma del idioma, y lo hace el sistema.
- **Porcentajes, recuento de la búsqueda y lista de autores** van en el idioma de los textos, aunque el sistema esté en otro.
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
| `ningúnTextoVaEnMayúsculas` | Mayúsculas escritas en el texto |

`swift test`: 1.871 pruebas, todas pasan. Autotest, partes `settings`, `menubar`, `info`, `mini`, `search`, `text`, `sidebar`, `video` y `firstrun` en español y en inglés, y `lyrics`, `motion`, `player` y `pages` en español: sin fallos (`search`, `motion` y `player`, a la segunda: fallaba una comprobación de tiempo, de ventana tapada o de repintados).

Quien añada un texto y falle una de ellas, que mire primero cómo lo llama Música.

## Sin comprobar

- **El diálogo del permiso en español.** El texto está en la app compilada; verlo exige abrirla en un Mac que no lo haya concedido.
- **Cómo pronuncia VoiceOver** las frases: se ha leído el texto que recibe, no se ha oído.
- **Elegir en el menú del tamaño con el ratón.** Se comprueba lo que enseña y que se pone al día al cambiarlo desde fuera; abrirlo pararía el autotest.
