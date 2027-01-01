# Fase 10 — El color de la página, los botones encendidos y el cristal sin foco

Rama `trabajo/fase-10-tinte`. Equipo: macOS 27.3, pantalla con HDR. Todo con `UIPreview` (datos inventados) y una app de prueba aparte, en segundo plano y sin música. Lo que se dice de Música sale de capturas suyas, medidas píxel a píxel: nueve en modo oscuro y dos en claro, una con un álbum casi negro y otra con uno blanco. Las capturas no están en el repositorio.

## Qué ha cambiado

| | Antes | Ahora |
| --- | --- | --- |
| Color de un álbum en modo oscuro | El que da Apple con la carátula, casi entero: una carátula clara daba una página clara | Ese color, con su tono y su viveza, a una claridad fija y oscura |
| Álbumes casi negros o grises | El fondo de siempre | Su color, como los demás |
| Barra lateral, letra y cola | El color solo pasaba por debajo en modo oscuro y si era oscuro | Siempre, también en modo claro |
| Fondo de la letra | Uno propio, casi opaco, con el color de lo que suena | En una página con color, ninguno, como la cola. En las demás, el de antes |
| Botones encendidos de la cápsula | Sobre una página con color, blanco o negro con un sombreado | El color de énfasis y nada más |
| La cápsula en modo claro | Siempre clara | Oscura, con el texto blanco, sobre un álbum oscuro |
| Texto de la página | El del sistema, blanco o negro | El color de la página, más claro u oscuro en una cantidad fija |
| Fila elegida en un álbum | El azul del sistema para listas, `0063e1` | El de énfasis, `0070f4` |
| Títulos de la barra lateral | Los que pone la lista, 2,2:1 sobre una página blanca | El secundario del sistema, 3,1:1, que es el de Música en claro y en oscuro |
| Estrella de una favorita | Amarilla en todas partes, y en la cápsula no salía | Gris en los álbumes con color; amarilla en las demás listas y en la cápsula |
| Duración de una canción | Cortada al segundo | Redondeada |
| Ancho de la barra lateral | 238 puntos, 260 con los iconos grandes | 208, como la de Música |

## De dónde sale el color

El color que Apple manda con la carátula, pasado a [OKLab](https://bottosson.github.io/posts/oklab/), con la claridad en 0,30 y lo que se sale de sRGB recortado. En los tres álbumes que se han podido comparar sale el de la captura, como mucho a un paso de 255:

| Apple manda | Música pinta | Presto pinta |
| --- | --- | --- |
| `fba28e` | `5a0c00` | `590c00` |
| `3a3b55` | `2a2b44` | `2a2b44` |
| `0f1116` | `101216` | `0f1116` |

Lo de la biblioteca llega de Apple sin ese color. Se usa el de la carátula del catálogo, que viene en la misma respuesta, y se guarda con lo demás: la página sale ya con él. Una playlist guardada antes sin color lo coge la primera vez que se abre.

- **En modo claro** el color de la página es el de Apple. En los dos álbumes comparados sale el de Música, y el de las columnas también: `898d9e` en el oscuro y `eeeeee` en el blanco.
- **Una carátula ya más oscura** se queda con su color, como en el tercer álbum.
- **Un gris del todo** se tiñe igual. En las capturas no hay ninguno con el que saber qué hace Música.
- **Con «Aumentar contraste»** sigue sin haber color.

## El texto de la página

Música no usa los `textColor1…4` que manda Apple con la carátula: en un álbum llegan azules (`52d7f2`) y ella escribe casi en blanco. Lo que hace es sumar lo mismo a los tres canales del color de la página, o restarlo si la página es clara:

| | De 255 | De dónde sale |
| --- | --- | --- |
| Título y canciones, página oscura | +234 | `090d1e` → `f3f9ff` y `5a0c00` → `fffbe8` |
| Título y canciones, página clara | −185 | `ffffff` → `464646` |
| Número, duración y pie | ±128 | `090d1e` → `898d9e`, `5a0c00` → `da8c7e` y `ffffff` → `808080` |

Presto hace lo mismo y, si no llega a 4,5:1, separa el texto un poco más. En la página blanca pasa con el secundario: el de Música se queda en 3,95:1. Las tarjetas de debajo pintan sus dos textos en una sola imagen de un color, así que su subtítulo es el del título más transparente, con el mismo contraste.

De una página clara que no sea blanca no hay captura: se aplica la misma resta.

## Los colores vivos

| | Música | Presto |
| --- | --- | --- |
| Iconos de la barra lateral, álbum oscuro en claro | `0055d1`, 2,0:1 | Igual |
| Iconos de la barra lateral y botón encendido, álbum claro | `0070f4`, sin tocar | El de énfasis, sin tocar |
| Botón encendido en la cápsula oscura | Aclarado: `589fe2`, `6eb0ec` o `97b9f6` según el cristal, entre 4,6:1 y 4,8:1 | Aclarado hasta 4,5:1 |
| Fila elegida en un álbum | `0070f4` en claro y `017aff` en oscuro | Igual en claro; en oscuro, lo justo por debajo para que el texto blanco llegue a 4,5:1 |
| «Borrar», en la cola | — | Oscurecido hasta 4,5:1: es un texto |

Los iconos sobre un álbum oscuro no llegan a 3:1 en ninguna de las dos apps. Llevan el nombre al lado, en negro a más de 6:1, y no son la única señal. Con «Aumentar contraste» las páginas no llevan color y nada de esto se aplica.

Sobre un álbum de color medio, el botón encendido de la cápsula se queda entre 3:1 y 4,5:1: más blanco no se distinguiría de los apagados.

En una página sin color y en modo oscuro también se aclara, que en Música es `6eb0ec`. En modo claro se queda el de énfasis.

El «…» de las canciones va del gris de la duración; en Música, `808080` en el blanco y `777e8e` en el oscuro. La tabla de Canciones lo lleva en el de énfasis, también como Música.

La estrella, gris en las filas de un álbum con color, es amarilla en la misma Música en la biblioteca por artistas y en la cápsula. En la cápsula solo sale si la canción es favorita, y no se pulsa.

## Lo que cuesta cambiar de álbum

Hilo principal por cambio, mediana de 24, en Release y alternando esta rama con `77806d45`, que es de antes del tinte y de lo demás de esta tanda:

| | Sin panel | Con la letra | Capas | Pintados |
| --- | --- | --- | --- | --- |
| `77806d45` | 68, 109 y 107 ms | 100, 113 y 112 ms | 219 | 3 |
| Ahora | 67, 111 y 114 ms | 71, 113 y 122 ms | 228 | 3 |

Entre pasadas hay más diferencia que entre versiones: el Mac estaba en uso. No se ve que cueste más, y tampoco se puede descartar que sean unos milisegundos.

## El ancho de la barra lateral

En cuatro capturas de Música mide entre 207,6 y 208,6 puntos; 208 es también lo que da el sistema por su cuenta. Vale para todos los tamaños de icono y se puede ensanchar hasta 320. Lo que no cabe se corta con puntos (en español, el final de «Añadido recientemente»), y con el texto ampliado baja de línea.

El sistema guarda el ancho aunque nadie lo haya tocado. Por eso, una sola vez, a quien la tenga en 238 o en 260 justos se le pone en 208. Cualquier otro ancho se respeta.

## Los botones

«Diferenciar sin color» y «Aumentar contraste» ponen el sombreado detrás del que está encendido. En el minirreproductor no cambia nada: allí lo encendido va en blanco sobre la carátula, igual que lo apagado, y sin el sombreado no se distinguiría.

## El cristal cuando la ventana no está delante

**Se queda como estaba: no hay forma pública de mantenerlo.** Al perder el foco, el sistema le quita al cristal la refracción del borde y el brillo, y deja el desenfoque liso. Se ha mirado en las capas si algo de esto lo evita, y nada lo hace:

- `appearsActive`, `controlActiveState` y `materialActiveAppearance`, en el cristal y en la raíz. El primero cambia el color del texto de los botones, no el cristal.
- `NSGlassEffectView`, `GlassEffectContainer`, el cristal claro, el teñido y el interactivo.
- Otros tipos de ventana: paneles, paneles que no activan, ventanas hijas, sin borde, y a otros niveles.
- Una ventana que dice ser la principal y la del teclado, con sus avisos.

Solo lo consigue un método privado de `NSWindow`, y no se usa. `Material` sí se puede dejar activo con API pública, pero no es cristal ni sigue el control de Ajustes.

**Lo que cuesta perder el foco,** en Release y simulando el cambio con ese método, solo en la prueba:

| | Pintados | Capas | Hilo principal |
| --- | --- | --- | --- |
| En un álbum | 1 | 179 | 31–34 ms |
| En Inicio | 1 | 169 | 25–27 ms |
| Sin tocar nada, segundo y medio | 0 | 0 | 0,2 ms |

Volver cuesta lo mismo. Casi todas las capas son filas de la barra lateral, y las repinta el sistema: una lista suya de 21 filas, sin nada nuestro, ya son 145 capas y 12–25 ms; las páginas no se vuelven a evaluar, solo sus carátulas animadas, para pararse. Mantener el cristal no quitaría ese pintado.

**El brillo extra (HDR).** El cristal con aspecto activo lo pidió siempre en una ventana de detrás, 5 de 5. Sin ese aspecto, 1 de 3, y en esa había otra prueba abierta a la vez. Sin cristal, 0 de 2. O sea que mantenerlo activo tendría la pantalla en 1,2 todo el rato que la ventana se vea, también en segundo plano.

## Sin comprobar

- Modo claro contra Música en una página de color medio, o clara sin ser blanca.
- La letra sobre carátulas claras: en Inicio, los versos que no se cantan se quedan entre 2,3:1 y 3,5:1, según lo que pase por debajo, también con su fondo propio: los más lejanos van además desenfocados. Con «Reducir transparencia», la columna la hace opaca el sistema.
- «Reducir transparencia» y «Aumentar contraste» encendidos de verdad en el Mac.
