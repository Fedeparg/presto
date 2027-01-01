# Fase 10 — El color de la página, los botones encendidos y el cristal sin foco

Rama `trabajo/fase-10-tinte`. Equipo: macOS 27.3, pantalla con HDR. Todo con `UIPreview` (datos inventados) y una app de prueba aparte, en segundo plano y sin música. Lo que se dice de Música sale de capturas suyas en modo oscuro.

## Qué ha cambiado

| | Antes | Ahora |
| --- | --- | --- |
| Color de un álbum en modo oscuro | El que da Apple con la carátula, casi entero: una carátula clara daba una página clara | Ese color, con su tono y su viveza, a una claridad fija y oscura |
| Barra lateral, letra y cola en modo oscuro | El color solo pasaba por debajo si era oscuro | Siempre |
| Fondo de la letra | Uno propio, casi opaco, con el color de lo que suena | Ninguno, como la cola |
| Botones encendidos de la cápsula | Sobre una página con color, blanco o negro con un sombreado | El color de énfasis y nada más |

## De dónde sale el color

El color que Apple manda con la carátula, pasado a [OKLab](https://bottosson.github.io/posts/oklab/), con la claridad en 0,30 y lo que se sale de sRGB recortado. En los dos álbumes que se han podido comparar sale el de la captura: uno exacto y el otro a un paso de 255.

Es el mismo dato en el catálogo y en la biblioteca, así que no depende de desde dónde se abra.

- **En modo claro no cambia nada.** No hay capturas de Música con las que comparar. El color tampoco pasa bajo las columnas: sus iconos, en el color de énfasis, no llegan a 3:1 sobre un color.
- **Una carátula ya más oscura** se queda con su color. No se sabe si Música la aclara.
- **Con «Aumentar contraste»** sigue sin haber color.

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

Volver cuesta lo mismo. Casi todas las capas son filas de la barra lateral, que cambian de color como en cualquier app; las páginas no se vuelven a evaluar, solo sus carátulas animadas, para pararse. Mantener el cristal no quitaría ese pintado.

**El brillo extra (HDR).** El cristal con aspecto activo lo pidió siempre en una ventana de detrás, 5 de 5. Sin ese aspecto, 1 de 3, y en esa había otra prueba abierta a la vez. Sin cristal, 0 de 2. O sea que mantenerlo activo tendría la pantalla en 1,2 todo el rato que la ventana se vea, también en segundo plano.

## Sin comprobar

- Modo claro contra Música.
- La letra sobre carátulas claras: en Inicio, los versos que no se cantan se quedan entre 2,2:1 y 3:1, según lo que pase por debajo. El fondo que se ha quitado estaba para eso. Con «Reducir transparencia», la columna la hace opaca el sistema.
- «Reducir transparencia» y «Aumentar contraste» encendidos de verdad en el Mac.
