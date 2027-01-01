# Fase 10 — La memoria que se queda después de usar la app

Rama `trabajo/fase-10-memoria`, sobre `prueba/enero-1` (`e5cf2b02`). Medido con `UIPreview` en Release, el mismo asignador que la app, datos inventados (800 álbumes, 6.000 canciones), sin red, sin vídeos y sin sonido. **No se ha medido en la app real.**

## 1. El caso

La app del dueño, tras 14 minutos de uso: **264 MB, sin moverse en seis minutos**. Había pasado por Inicio, Álbumes, Canciones, la letra y el minirreproductor.

## 2. Qué sube una vez y qué sube en cada vuelta

`Scripts/memoria.sh` da siempre la misma vuelta: Inicio, Álbumes y Canciones hasta el final, una playlist de mil, ocho álbumes abiertos y cerrados, la letra, el minirreproductor y otra vez Inicio. En megabytes:

| | Antes | Después |
| --- | --- | --- |
| Al abrir | 81 | **66** |
| Inicio, recorrido | 110 | **81** |
| Álbumes, hasta el final | 139 | **94** |
| Canciones, hasta el final | 247 | **214** |
| Una playlist de mil, hasta el final | 193 | **136** |
| Ocho álbumes abiertos y vuelta | 149 | **98** |
| La letra a toda la ventana | 166 | **104** |
| El minirreproductor, abierto | 173 | **110** |
| De vuelta en Inicio, vueltas 1 a 5 | 172, 150, 151, 150, 174 | **102, 103, 103, 121, 120** |
| Veinte segundos después | 174 | **120** |

**No hay fuga que se note.** En una de las cinco vueltas la cifra da un salto de unos 20 MB y se queda ahí, antes y después del cambio. Es la vuelta en la que Canciones llega más alto, y lo que crece son huecos del asignador: los objetos vivos de la primera a la quinta pasan de 81,1 a 85,3 MB. El problema era lo que subía una vez y se quedaba.

## 3. Quién retenía cada parte

Antes, de vuelta en Inicio tras una sola vuelta (otra pasada que la de la tabla): 147 MB, 66 más que al abrir. Lo de las cachés se ha medido vaciándolas.

| Qué | Cuánto | Por qué |
| --- | --- | --- |
| Textos de tarjeta ya pintados (`CaptionPainter`) | 28 MB | La caché tenía un tope de 16, pero contaba una copia y había dos: la nuestra y la que hace CoreAnimation al enseñarla. Además guardaba cuatro bytes por píxel de un texto de un solo color |
| Carátulas que ya no se ven (caché de Nuke) | 16 MB | Lo mismo: dos copias de cada una. El tope de 20 MB eran 40 |
| Carátulas que sí se ven | 27 MB, también al abrir | La mitad sobraba, por lo mismo |
| Montones de objetos (`Malloc Small`) | 14 MB | SwiftUI, AppKit y huecos entre objetos. No crece en las vueltas siguientes |
| Páginas ya dejadas | 0 | Se sueltan: al salir de Canciones se devuelven más de 100 MB |
| Minirreproductor cerrado | 0 | Su modelo desaparece al cerrar la ventana |
| Modelos de las páginas de la biblioteca | 2,6 MB | 900 álbumes, 3.000 canciones, 300 artistas y lo reciente, leídos todos a la vez. Medido aparte, leyéndolos como la app de una biblioteca inventada |

La copia doble es de cualquier imagen corriente: 60 imágenes que suman 34 MB ocupaban 77 al ponerlas en pantalla. El comentario de `ArtworkPipeline` decía lo contrario (1,5 bytes por píxel); eran 8.

### Canciones

**Es lo que más pesa, y mientras está abierta.** Recorrida hasta el final llega a 245 MB, y ni diez segundos quieta ni volver arriba lo bajan (244 y 243): la lista perezosa no suelta lo que ya ha montado. Solo se suelta al cambiar de página. El reparto se parece al de la app del dueño:

| | Dueño, 264 MB | `UIPreview`, en Canciones, 245 MB | `UIPreview`, en otra página, 147 MB |
| --- | --- | --- | --- |
| Malloc Small | 106 | 89 | 49 |
| Sin categoría | 38 | 66 | 13 |
| CoreAnimation | 58 | 49 | 36 |
| CG Raster Data | 44 | 28 | 35 |

Así que lo más probable es que tuviera Canciones delante. No está comprobado: no se ha mirado qué página tenía. Aquí no se ha tocado, porque esa página se está rehaciendo como tabla en `trabajo/fase-10-tabla-canciones`.

## 4. Qué se ha cambiado

- **Una sola copia de cada carátula.** `ArtworkSurfaceDecoder` la deja, ya reducida, en una memoria compartida que CoreAnimation enseña tal cual. Cuesta 0,13 ms por carátula de 384 píxeles, fuera del hilo principal. El tope de 20 MB sigue igual y ahora es de verdad.
- **Los textos, a un byte por píxel.** Se guarda la opacidad, y el blanco o el negro lo pone la vista. Caben los mismos en la cuarta parte.
- Con un aviso de poca memoria se sueltan también esos textos, que antes no se soltaban.

Ninguna página se suelta antes que antes ni se guarda menos: volver atrás es lo mismo.

### Si va igual de rápido

Inicio, con el Mac para él solo, dos pasadas de cada uno alternadas (cinco vueltas por pasada, ventana aparcada):

| Inicio | Tirones, ms/s, antes | Después | Hilo principal, ms/s, antes | Después |
| --- | --- | --- | --- | --- |
| Despacio | 10,5 y 9,5 | 9,7 y 10,7 | 313 y 327 | 314 y 318 |
| Con impulso, bajar | 13,2 y 13,0 | 11,2 y 10,7 | 239 y 242 | 248 y 239 |
| Con impulso, volver | 7,6 y 8,2 | 6,3 y 7,8 | 266 y 265 | 264 y 275 |

Las instrucciones del hilo principal tampoco cambian (2.625 → 2.638, 4.117 → 4.167 y 4.652 → 4.652 millones). En Álbumes, con el Mac ocupado, son 6.951 → 6.869 al bajar y 6.829 → 6.829 al volver.

Un aviso: sumando todas las pasadas de Inicio, casi todas con el Mac ocupado, el **peso** de [fase-10-tarjetas-ligeras.md](fase-10-tarjetas-ligeras.md) sale algo mayor: 8,8 → 11,8, 7,9 → 9,4 y 10,4 → 12,3 ms/s (49 vueltas de cada uno, error de 0,6 a 1,6). No se ve en los tirones con el Mac libre. Si el dueño notara Inicio peor, las carátulas van en un commit aparte y se puede quitar solo ese.

Se ve igual: en capturas de Inicio y Álbumes, en claro y en oscuro, el píxel que más cambia lo hace en 8 de 255.

## 5. Lo que queda

- Canciones, mientras está abierta: entre 174 y 236 MB recorrida entera. Es la tabla de la otra rama.
- Con las cachés vacías quedaban 97 MB tras tres vueltas y 116 tras cinco, entre 30 y 50 más que al abrir. Son de SwiftUI, AppKit y el asignador; no se ha encontrado nada nuestro que los sujete.
- Con las carátulas animadas en marcha no se ha medido.

## 6. Cómo repetirlo

`Scripts/memoria.sh` compila, abre la ventana aparcada detrás y deja en `build/memoria` lo que dicen `footprint`, `vmmap` y `heap` en cada momento. `Scripts/memoria.sh 1` da una sola vuelta. `PRESTO_MEMORY_STEPS` elige qué páginas; con `filas`, mira si Canciones suelta algo al quedarse quieta.
