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
  uno más de una tarjeta a la siguiente (`resizingIsSmooth`).
- **Los lados van de cuatro en cuatro puntos** y la diferencia la pone la separación, que se queda a dos puntos o menos de
  la de Música. Lo que asoma la siguiente no cambia, y al arrastrar el borde se rehacen muchas menos tarjetas.
- **Cada corte tiene margen.** Con la página justo en uno, un punto de más o de menos cambiaba todas las tarjetas. Ahora hay
  que pasarse 12 puntos, a la ida y a la vuelta (`PageLayoutMemory`). Al cerrar la cola, la página vuelve a lo que tenía
  antes de abrirla. Si la ventana cambia de golpe más de 60 puntos, no se cuenta lo de antes.
- **El tope de seis a partir de 1200 no está medido en la app.** No hay captura de Música más ancha que 1512. Sale de la
  hoja de estilo pública de su versión web, que tampoco pasa de seis.
- Por debajo de 700 tampoco hay captura: se conservan los mínimos que ya había (120 y 200 puntos de lado).
- La rejilla usa el mismo lado que las filas y reparte el hueco que sobra.
- El esqueleto usa las mismas medidas.
- **Una carátula distinta cada 20 puntos, no a cada punto** (`ArtworkStep`). Se pide el escalón de arriba y se reduce al
  pintar, así que nunca se amplía. De 1200 a 1512 puntos de página son como mucho cuatro tamaños. Lo que se baja por
  adelantado (`ArtworkForecast`) pide el mismo escalón.
- **Al redimensionar se pide lo justo.** Si la ventana se estrecha, la imagen que ya se ve es mayor y vale (hasta el doble;
  más, reducirla la estropea). Si se ensancha, la nueva se pide cuando lleva 300 ms quieta (`PageResizing`).

Lo que cuesta redimensionar, con la parte `cards` del autotest (pasos de 4 puntos, Inicio, `UIPreview`). «Antes» es la
versión anterior a las tarjetas que crecen, medida por la revisión con una sonda igual:

| | Antes | Al crecer las tarjetas | Ahora |
|---|---|---|---|
| De 1326 a 1512: imágenes pedidas | 38 | 31 | 7 |
| De 1512 a 1000: imágenes pedidas | 25 | 92 (64 distintas) | 0 |
| De 1000 a 1512: imágenes pedidas | sin medir | 98 (61 distintas) | 11 |
| Abrir la cola a 1512: imágenes pedidas | 14 | 37 (22 distintas) | 32 (17 distintas) |
| Cerrar la cola | 0 | 0 | 0 |
| De 1326 a 1512: tarjetas rehechas, pequeñas y grandes | 183 | 671 | 174 |
| De 1512 a 1000: tarjetas rehechas | 505 | 1.812 | 506 |
| De 1000 a 1512: tarjetas rehechas | sin medir | 1.828 | 489 |
| Abrir la cola: tarjetas rehechas | 34 | 196 | 147 |

Las imágenes que se piden al abrir la cola son casi todas suyas: de 31 peticiones, 28 son sus 14 miniaturas, pedidas dos
veces cada una. Las otras tres son de una tarjeta que asoma por la derecha mientras la página encoge.

## Tarjeta grande

Medidas de las capturas y de la hoja pública de Apple: proporción 3:4, radio 10, 16 de margen a los lados y 15 abajo,
antetítulo y subtítulo de 11 puntos, título de 13 en seminegrita. El texto usa los estilos del sistema que miden eso
(`subheadline` y `headline`) y crece con el tamaño de letra.

**La imagen.** Apple sí tiene imagen vertical para estas tarjetas: `editorialArtwork.superHeroTall` (1680×2240), y vídeo:
`editorialVideo.motionTallVideo3x4`. Para un álbum, esa imagen es la misma carátula con su reflejo difuminado debajo.
- Si la tarjeta trae una imagen vertical, la llena sin más.
- Si es cuadrada, `CardBackdrop` hace lo mismo que Apple: la carátula arriba y, debajo, su reflejo cada vez más borroso.
  Junto al borde casi no lo está: con el mismo desenfoque en todo el reflejo, en un dibujo de líneas nítidas se veía dónde
  acababa la carátula. Es una imagen de 63 píxeles de ancho que se estira: no hay ningún desenfoque en marcha al desplazar la
  página, y ocupa unos 9 KB por tarjeta.
- El reflejo se saca una vez y siempre fuera del hilo principal. Una tarjeta cuya imagen ya estaba en memoria, pero de la
  que no se sabía nada, sale primero con la carátula y el color de fondo, y el reflejo un momento después.
- El vídeo se pide siempre vertical. Si solo lo hay cuadrado, va arriba, con el reflejo debajo.

**Que se lea.** Todo el texto es blanco. De la imagen se guarda lo más claro que hay a cada altura, y detrás del texto se
pone un velo solo si hace falta: sobre una imagen oscura, nada.
- **El de siempre es suave y del color de la imagen.** Música no pone ninguno: sobre su naranja, la letra blanca se queda
  en 2,3:1, y sobre un amarillo no llega a 1,6:1. Aquí se llega a 2,4:1 en una imagen de color vivo y a 3,2:1 en una gris o
  blanca, y la letra lleva una sombra discreta, que no está contada. **Es menos de lo que piden las pautas de accesibilidad
  para letra pequeña (4,5:1)**: una decisión, para que una tarjeta naranja siga siendo naranja. Con 5:1 era marrón.
- **No es negro**, sino un tono oscuro de la propia imagen (`CardInk`): el negro ensucia los colores claros.
- **Con «Aumentar contraste»**, negro y 7:1 sobre cualquier imagen, antetítulo en blanco y sin sombra.
- El antetítulo es el color de la tarjeta aclarado, como el de Música, y tira a blanco hasta el 88 % del contraste del resto.
- El degradado mide una parte de la tarjeta (34 % del alto), no 56 puntos siempre.
- La prueba recorre 729 colores en los dos modos. Con vídeo se cuenta con lo más claro de toda la imagen fija; si el vídeo
  tuviera algo aún más claro, el contraste sería menor: no se mide cada fotograma.

**La sombra** es suave, y la da una forma quieta puesta detrás: la de la tarjeta entera habría que rehacerla en cada
fotograma del vídeo. Para que la fila no la corte, ni tampoco el aro del foco, la fila sube y baja diez puntos más que las
tarjetas, sin ocuparlos en la página.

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
- Con el teclado, salen al llegar a la tarjeta y el tabulador pasa a ellos. Responden al espacio y a Intro. Para «…», Intro
  se convierte en un espacio: SwiftUI no deja abrir un `Menu` desde código.
- Con el menú abierto no desaparecen, aunque el ratón se vaya de la tarjeta.
- VoiceOver no los ve: ya los tiene como acciones de la tarjeta.
- No existen mientras no se enseñan: en reposo no cuestan nada.

## Cápsula

`PrestoMark` es el dibujo de `design/icono/plantilla.svg` («Dos cuñas») como `Shape`, de un solo color y 24 puntos de alto
(la manzana de Música mide unos 25), centrado donde va el título. VoiceOver sigue diciendo que no se reproduce nada.

## Carátulas en marcha

**Seis como mucho en cada ventana.** Son las que más se ven, empezando por arriba y de izquierda a derecha; las demás se
quedan con su imagen. Lo reparte `MotionSettings`:

- Solo con la página quieta, y un cuarto de segundo después, para que no se queden los sitios las que antes supieron si
  tenían vídeo.
- La que ya se mueve y se sigue viendo al menos a medias conserva el suyo, aunque aparezcan otras por encima: desplazarse no
  para unas para arrancar otras.
- La que se ha quedado asomando o fuera lo deja solo si otra que se ve más lo está esperando, y con el fundido de siempre.

Contadas con `motion-count` en `UIPreview`, con la página arriba del todo (sin tope → con él):

| Ventana | Inicio | Inicio, todo con vídeo | Novedades, todo con vídeo | Álbumes, todo con vídeo |
|---|---|---|---|---|
| 900×648 | 3 → 3 | 6 → 6 | 8 → 6 | 9 → 6 |
| 1512×897 | 5 → 5 | 18 → 6 | 21 → 6 | 24 → 6 |
| 2200×897 | 5 → 5 | 11 → 6 | 14 → 6 | 18 → 6 |

- «Inicio» lleva vídeo solo donde lo ponen los datos de prueba. «Todo con vídeo» es el peor caso, que con Apple no se da:
  muchos álbumes no tienen.
- Las ventanas se quedan en 897 de alto porque no caben más en la pantalla.

## En qué sigue siendo distinto

- **El reflejo es nuestro**, no el de Apple, mientras la tarjeta no traiga `superHeroTall`.
- **El velo y el antetítulo.** Sobre imágenes claras hay un velo suave donde Música no pone nada, y el antetítulo es algo más
  blanco.
- El motivo, los artistas, si se escribe el título, la hora de emisión y la imagen vertical llegan con la rama de la
  portada. Aquí `showsTitle` y `airing` están declarados igual que allí, para que la fusión sea limpia.

## Pruebas

Cada cosa de aquí tiene la suya, y se ha comprobado rompiéndola que falla: el tamaño contra la tabla de Música y su margen
en los cortes, lo que se pide al redimensionar, el reparto de las seis carátulas, el reflejo, el velo en 729 colores, la
chapa de directo y su repintado, los botones con el ratón, con el menú abierto y con el teclado, y la cápsula.

Una ventana que no se enseña no abre menús. De «…» se comprueba que ofrece lo mismo que el clic derecho, y que Intro deja
pulsado el espacio en su ventana. El autotest se ha pasado en segundo plano, así que lo que exige tener la app delante
(atajos y clics en la barra lateral) queda sin probar.

## Sin comprobar

- Con la app real y la cuenta de verdad: todo se ha visto con los datos inventados de `UIPreview`.
- **Un dibujo blanco sobre un color vivo.** Detrás del texto puede quedar en unos 2,5:1, sin contar la sombra: lo que se
  pide depende de lo viva que es la media. Pedir más oscurecería también las lisas, que es lo que no se quería.
- El aro del foco y la sombra, con la app delante y el tabulador de verdad.
- El aspecto de Música en una ventana de más de 1512 puntos.
