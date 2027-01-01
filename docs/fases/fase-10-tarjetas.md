# Fase 10 — Tarjetas como las de Música, y la cápsula vacía

Rama `trabajo/fase-10-tarjetas`. Lo que se veía distinto poniendo las dos apps una al lado de la otra: el tamaño de las
tarjetas al cambiar la ventana, la tarjeta grande, los botones al pasar el ratón y la cápsula cuando no suena nada.

## Resumen

| | Antes | Ahora |
|---|---|---|
| Tamaño | Lado casi fijo (unos 190 puntos): en una ventana más ancha caben más | El número casi no cambia y crecen las tarjetas |
| Tarjeta grande | Carátula cuadrada y debajo un color liso | La imagen llena la tarjeta 3:4, con el texto encima |
| Antetítulo | Blanco al 85 % | Del color de la tarjeta, aclarado |
| Ratón encima | Solo reproducir; en la grande, arriba | Reproducir a la izquierda y «…» a la derecha, en todas |
| Nada sonando | «No se reproduce nada» | El símbolo del icono de Presto |

## Tamaño según la ventana

Medido en capturas de Música a 2x, en puntos:

| Ancho de la página | Pequeñas | Lado | Grandes | Ancho | Separación |
|---|---|---|---|---|---|
| 772 | 4 | 159,5 | 3 | 218 | 16 |
| 858 | 4 | 181 | 3 | 246,8 | 16 |
| 1117 | 5 | 189,5 | 4 | 241,7 | 20 |
| 1303 | 6 | 185,6 | 4,5 | 254 | 20 |

La regla que cuadra con las cuatro filas, a menos de un punto: **(página − 34 de margen − 36 que asoman) / número de
tarjetas** es lo que hay de una a la siguiente. `PageLayout` hace eso, y `matchesMusic` lo comprueba con esta tabla.

- El número solo salta en 480, 700, 1000 y 1200 puntos de página. Entre dos saltos, un punto más de ventana es como mucho
  uno más de tarjeta (`resizingIsSmooth`). Los lados son puntos enteros.
- **El tope de seis a partir de 1200 no está medido en la app.** No hay captura de Música más ancha que 1512. Sale de la
  hoja de estilo pública de su versión web, que tampoco pasa de seis.
- Por debajo de 700 tampoco hay captura: se conservan los mínimos que ya había (120 y 200 puntos de lado).
- La rejilla usa el mismo lado que las filas y reparte el hueco que sobra.
- El esqueleto usa las mismas medidas.
- **Una carátula distinta cada 20 puntos, no a cada punto** (`ArtworkStep`). Se pide el escalón de arriba y se reduce al
  pintar, así que nunca se amplía. De 1200 a 1512 puntos de página son como mucho cuatro tamaños. Lo que se baja por
  adelantado (`ArtworkForecast`) pide el mismo escalón.

## Tarjeta grande

Medidas de las capturas y de la hoja pública de Apple: proporción 3:4, radio 10, 16 de margen a los lados y 15 abajo,
antetítulo y subtítulo de 11 puntos, título de 13 en seminegrita. El texto usa los estilos del sistema que miden eso
(`subheadline` y `headline`) y crece con el tamaño de letra.

**La imagen.** Apple sí tiene imagen vertical para estas tarjetas: `editorialArtwork.superHeroTall` (1680×2240), y vídeo:
`editorialVideo.motionTallVideo3x4`. Para un álbum, esa imagen es la misma carátula con su reflejo difuminado debajo.
- Si la tarjeta trae una imagen vertical, la llena sin más.
- Si es cuadrada, `CardBackdrop` hace lo mismo que Apple: la carátula arriba y, debajo, su reflejo cada vez más borroso. El
  reflejo se calcula una vez, fuera del hilo principal, en una imagen de 64 píxeles de ancho que se estira. No hay ningún
  desenfoque en marcha al desplazar la página, y ocupa unos 8 KB por tarjeta.
- El vídeo se pide siempre vertical. Si solo lo hay cuadrado, va arriba, con el reflejo debajo.

**Que se lea.** Todo el texto es blanco. De la imagen se guarda lo más claro que hay a cada altura, y detrás del texto se
pone el negro justo para llegar a 5:1 (7:1 con «Aumentar contraste»): sobre una imagen oscura, nada. El antetítulo es el
color de la tarjeta aclarado, como el de Música, y tira a blanco si hace falta para llegar a 4,5:1. La prueba recorre 729
colores. Con vídeo se cuenta con lo más claro de toda la imagen fija; si el vídeo tuviera algo aún más claro, el contraste
sería menor: no se mide cada fotograma.

**El título puede no escribirse** (`MediaCard.showsTitle`). Música no lo pone en «Heavy Rotation» y las demás mezclas,
porque ya va dibujado en la imagen. Cuándo, lo decide la portada con los datos de Apple (`trabajo/fase-10-portada-datos`:
`playlistType` e `isChart`). VoiceOver y la ayuda del ratón dicen siempre el nombre. El subtítulo tiene hasta tres líneas.

**En directo** (`MediaCard.airing`). Encima del texto sale la chapa azul «LIVE» de Música mientras se emite, y VoiceOver lo
dice lo primero. El azul del sistema se oscurece un poco: con letra blanca se queda en 4:1. No hay reloj en marcha: la
tarjeta se duerme hasta que empieza o acaba la emisión y entonces se repinta, una vez cada una. Las que no tienen hora, que
son casi todas, no esperan a nada.

Con el texto ampliado, el bloque no pasa de tres cuartos de la tarjeta; lo que se corta es el subtítulo.

## Botones

`CardButtons` pone los dos en todas las tarjetas: en las esquinas de abajo de la carátula; en la grande, justo encima del
texto, ocupe lo que ocupe; en las fichas de Buscar, arriba, porque abajo está el nombre; y en las bajas de los mejores
resultados, reproducir sobre la imagen y «…» al final. «…» abre `LibraryMenuItems`, lo mismo que el clic derecho.

- Un botón que no haría nada no sale: el de «…» solo está si la tarjeta tiene menú (`MediaCard.hasMenu`).
- Con el teclado, salen al llegar a la tarjeta y el tabulador pasa a ellos.
- VoiceOver no los ve: ya los tiene como acciones de la tarjeta.
- No existen mientras no se enseñan: en reposo no cuestan nada.

## Cápsula

`PrestoMark` es el dibujo de `design/icono/plantilla.svg` («Dos cuñas») como `Shape`, de un solo color y 24 puntos de alto
(la manzana de Música mide unos 25), centrado donde va el título. VoiceOver sigue diciendo que no se reproduce nada.

## Carátulas en marcha

Cuántas se mueven a la vez con la página arriba del todo, contadas con `motion-count` en `UIPreview` (antes → ahora):

| Ventana | Inicio | Inicio, todo con vídeo | Novedades, todo con vídeo | Álbumes, todo con vídeo |
|---|---|---|---|---|
| 900×648 | 3 → 3 | 6 → 6 | 8 → 8 | 9 → 9 |
| 1512×897 | 6 → 5 | 19 → 18 | 21 → 21 | 24 → 24 |
| 2200×897 | 7 → 5 | 26 → 11 | 30 → 14 | 36 → 18 |

- «Inicio» lleva vídeo solo donde lo ponen los datos de prueba: las tarjetas grandes y una pequeña. «Todo con vídeo» es el
  peor caso, que con Apple no se da: muchos álbumes no tienen.
- **La ganancia está en las ventanas anchas.** A 900 y a 1512 ya cabían casi las mismas que en Música, así que el número
  apenas baja. Si con música de verdad se mueven más de 5 o 6 a 1512, lo que falta es un tope o pararlas, no el tamaño.
- El Mac estaba compilando otras cosas: el procesador que imprime el recuento no sirve para comparar, y no se da aquí.
- Las ventanas se quedan en 897 de alto porque no caben más en la pantalla.

## En qué sigue siendo distinto

- **La sombra de la tarjeta grande.** La de Música lleva una suave; aquí la fila la recortaría, y no se ha puesto.
- **El reflejo es nuestro**, no el de Apple, mientras la tarjeta no traiga `superHeroTall`.
- **El antetítulo** es más blanco que el de Música sobre imágenes claras, y el velo más oscuro: allí no se llega a 4,5:1.
- El motivo, los artistas, si se escribe el título, la hora de emisión y la imagen vertical llegan con la rama de la
  portada. Aquí `showsTitle` y `airing` están declarados igual que allí, para que la fusión sea limpia.

## Pruebas

Nuevas: el tamaño contra la tabla de Música y al redimensionar, el reflejo, el contraste, el título que no se escribe, la
chapa de directo y los botones. De `swift test` entero fallan dos que no son de esta rama, el informe de la cola y la línea
de tiempo del vídeo: las corrige `c8e303e`, posterior al punto de partida de la rama. El autotest se ha pasado en segundo
plano, así que lo que exige tener la app delante (atajos y clics en la barra lateral) queda sin probar.

## Sin comprobar

- Con la app real y la cuenta de verdad: todo se ha visto con los datos inventados de `UIPreview`.
- El ratón de verdad: los botones se han visto simulando que está encima, porque las pruebas no mueven el ratón. Tampoco se ha
  abierto el menú de «…» con un clic.
- El aspecto de Música en una ventana de más de 1512 puntos.
