# Fase 10 — El color de la página, los botones encendidos y el cristal sin foco

Rama `trabajo/fase-10-tinte`. Equipo: macOS 27.3, pantalla con HDR. Todo con `UIPreview` (datos inventados) y una app de prueba aparte, en segundo plano y sin música. Lo que se dice de Música sale de capturas suyas en modo oscuro.

## Qué ha cambiado

| | Antes | Ahora |
| --- | --- | --- |
| Color de un álbum en modo oscuro | El que da Apple con la carátula, casi entero: una carátula clara daba una página clara | Ese color, con su tono y su viveza, a una claridad fija y oscura |
| Álbumes casi negros o grises | El fondo de siempre | Su color, como los demás |
| Barra lateral, letra y cola | El color solo pasaba por debajo en modo oscuro y si era oscuro | Siempre, también en modo claro |
| Fondo de la letra | Uno propio, casi opaco, con el color de lo que suena | En una página con color, ninguno, como la cola. En las demás, el de antes |
| Botones encendidos de la cápsula | Sobre una página con color, blanco o negro con un sombreado | El color de énfasis y nada más |
| Ancho de la barra lateral | 238 puntos, 260 con los iconos grandes | 208, como la de Música |

## De dónde sale el color

El color que Apple manda con la carátula, pasado a [OKLab](https://bottosson.github.io/posts/oklab/), con la claridad en 0,30 y lo que se sale de sRGB recortado. En los tres álbumes que se han podido comparar sale el de la captura, como mucho a un paso de 255:

| Apple manda | Música pinta | Presto pinta |
| --- | --- | --- |
| `fba28e` | `5a0c00` | `590c00` |
| `3a3b55` | `2a2b44` | `2a2b44` |
| `0f1116` | `101216` | `0f1116` |

Es el mismo dato en el catálogo y en la biblioteca, así que no depende de desde dónde se abra.

- **En modo claro** el color de la página es el de antes: no hay capturas de Música con las que comparar.
- **Una carátula ya más oscura** se queda con su color, como en el tercer álbum.
- **Un gris del todo** se tiñe igual. En las capturas no hay ninguno con el que saber qué hace Música.
- **Con «Aumentar contraste»** sigue sin haber color.

## Las columnas en modo claro

El cristal claro sobre una página oscura queda en un tono medio, y ahí se leía peor lo que va en color. Se ajusta eso, no el tinte:

| | Sin ajustar | Ahora |
| --- | --- | --- |
| Iconos de la barra lateral y botones encendidos | 1,5:1 | 3,4–3,8:1 |
| «Borrar», en la cola | 2,0–2,2:1 | 4,5:1 o más |
| Nombres de la barra lateral | 8,7:1 o más | Igual |
| Versos sin cantar | 2,3–2,6:1 | 2,8–3,4:1 |

Los iconos conservan el tono y solo bajan de luminancia. Sobre una página sin color no cambia nada.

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

- Modo claro contra Música.
- La letra sobre carátulas claras: en Inicio, los versos que no se cantan se quedan entre 2,3:1 y 3,5:1, según lo que pase por debajo, también con su fondo propio: los más lejanos van además desenfocados. Con «Reducir transparencia», la columna la hace opaca el sistema.
- «Reducir transparencia» y «Aumentar contraste» encendidos de verdad en el Mac.
