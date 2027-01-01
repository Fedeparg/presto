# Fase 10 — Que desplazarse y abrir álbumes vaya al ritmo de la pantalla

Rama `trabajo/fase-10-fluidez`, sobre `2614b9e`. Todo con `UIPreview` en Release y datos de mentira: 800 álbumes, 6.000 canciones, Inicio con carátulas animadas, un álbum de 15 y una playlist de 1.000. **No se ha abierto la app real, ni ha sonado nada, ni se ha usado la red.**

## 1. La respuesta

**¿Falta procesador? ¿Falta memoria? ¿Hay demasiadas cosas en un solo sitio? Lo tercero.** Todo lo que se ve lo construye un solo hilo, el principal, y lo hacía a golpes y en el peor momento. La pantalla pide un fotograma cada 8,3 ms.

| Pregunta | Lo medido | Conclusión |
| --- | --- | --- |
| ¿Procesador? | El hilo principal trabajaba entre 480 y 890 ms de cada segundo con la ventana delante. Los demás hilos, casi nada | No falta en el Mac: está todo en un núcleo, y a ráfagas |
| ¿Memoria? | Entre 98 y 114 MB, sin una lectura del disco por falta de memoria | No falta |
| ¿Gráfica? | Entre el 22 y el 54 % con la ventana delante | No falta |
| ¿Base de datos? | Leer y convertir un álbum, 0,1 ms; las 6.000 canciones, 3,9 ms | No es la causa |
| ¿Carátulas animadas? ¿Cristal? | Inicio, delante y ya con los arreglos, en tirones: entero 27 / 33 / 46; sin vídeos 22 / 29 / 47; sin cristal 23 / 34 / 39 | No son la causa: la diferencia es la que hay entre dos pasadas iguales |
| ¿Código de Presto? | Menos del 1 % de las muestras al desplazarse. El resto es SwiftUI y AppKit montando lo que Presto les pide | Se arregla pidiéndoles menos, o a mejor hora |

Lo que lo causaba, de mayor a menor:

1. **El ratón.** Para desplazarse hay que tenerlo encima, y cada fila que pasaba por debajo montaba sus botones y su menú para quitarlos en el fotograma siguiente. En una playlist se perdía la mitad de los fotogramas. Solo ocurre con la ventana delante: por eso no salía en las medidas con la ventana aparcada.
2. **La barra de herramientas al abrir un álbum**: más de 100 ms parada justo después de verse, casi todo por las órdenes del menú «…», que nadie ha abierto.
3. **Cada fila nueva de la rejilla**, hecha entera en un fotograma: entre 15 y 30 ms.

## 2. Antes y después, con la ventana delante

Un **tirón** es lo que un fotograma llega tarde. Se da en milisegundos por segundo de desplazamiento: Apple da por bueno hasta 5 y por crítico a partir de 10. «Peor» es la vuelta más larga del hilo principal. Cada cifra es de una sola pasada; las dos, la misma noche, en el mismo Mac y a 120 Hz.

| Página | Gesto | Tirones antes | Después | Fotogramas perdidos | Peor |
| --- | --- | --- | --- | --- | --- |
| Playlist de 1.000 | Despacio | 168 | **2,1** | 20 → 0,4 % | 33 → 13 ms |
| | Impulso, bajar | 388 | **30** | 44 → 6,0 % | 66 → 17 ms |
| | Impulso, volver | 482 | **18** | 51 → 4,6 % | 166 → 23 ms |
| Inicio | Despacio | 68 | **27** | 8,8 → 3,8 % | 23 → 17 ms |
| | Impulso, bajar | 59 | **33** | 8,6 → 4,5 % | 30 → 24 ms |
| | Impulso, volver | 127 | **46** | 15 → 6,5 % | 66 → 24 ms |
| Álbumes | Despacio | 26 | **16** | 4,2 → 4,2 % | 20 → 12 ms |
| | Impulso, bajar | 98 | **36** | 14 → 8,4 % | 30 → 16 ms |
| | Impulso, volver | 80 | **41** | 12 → 8,2 % | 25 → 15 ms |

Al primer gesto responde en 9–23 ms, antes y después.

| Abrir y volver, desde el clic | Antes | Después |
| --- | --- | --- |
| Álbum sin caché: primer cambio | 53 ms | 53 ms |
| Álbum sin caché: contenido | 225 ms | **139 ms** |
| Álbum sin caché: la parada más larga | 165 ms | **77 ms** |
| Álbum con caché: contenido | 73 ms | 74 ms |
| Álbum con caché: todo quieto | 209 ms | **116 ms** |
| Álbum con caché: la parada más larga | 131 ms | **74 ms** |
| Volver a la rejilla: contenido | 82 ms | 76 ms |

**No llega todavía a «mantequilla»**: Inicio y Álbumes con impulso siguen por encima de 10 ms/s. Lo que queda está en las tarjetas (apartado 5). La playlist, despacio, sí.

Entre dos pasadas iguales las cifras varían alrededor de un 15 %.

## 3. Qué se ha cambiado

### Lo que pasa por debajo del ratón al desplazarse no cuenta

`onRestingHover` (`Support/RestingHover.swift`) sustituye a `onHover` en las filas de canciones, las canciones destacadas de un artista, el botón de reproducir de las tarjetas y las flechas de las estanterías. Si la página se está moviendo, espera a que lleve 100 ms parada y señala lo que haya quedado debajo. **Con la página quieta todo es igual que antes.** Lo que sí se nota: al desplazarse ya no van apareciendo y desapareciendo los botones por el camino.

Tampoco se prepara ya para sonar cada canción por la que se pasa.

Efecto de este cambio solo, delante, en tirones (despacio / bajar / volver): playlist, 167 / 346 / 495 → 2,1 / 30 / 18; Inicio, 71 / 56 / 117 → 27 / 33 / 46; Álbumes, 15 / 54 / 51 → 16 / 36 / 41.

### El menú «…» de la barra se llena después

El sistema construye las órdenes de un menú de la barra aunque nadie lo abra, y mientras la coloca lo hacía varias veces: 95 de los 115 ms. Ahora el botón sale a la vez que la barra y sus órdenes, 300 ms después, o cuando la página deje de moverse.

- Hacerlas después cuesta entre 10 y 20 ms, y en una pasada costó 57. Ya no retrasa el contenido.
- **Quien abra el menú en esas tres décimas lo encontraría vacío.** El mismo menú está también en la cabecera de la página, con el clic derecho y en la barra de menús.
- Con la ventana aparcada, la parada más larga pasó de 132 a 52 ms sin caché y de 121 a 72 con ella.

### La rejilla de tarjetas va por filas

`CardGrid` es una lista perezosa de filas en lugar de un `LazyVGrid`. Este hace entera la fila que entra en un fotograma; una fila que es una sola vista la adelanta el sistema (en las muestras se le ve hacerlo; cómo lo reparte no está documentado). La captura de antes y la de después son idénticas byte a byte.

- Con la ventana aparcada, en tirones (despacio / bajar / volver): 19 / 64 / 42 → 8 / 20 / 22. La peor vuelta, de 33 ms a 16.
- Las flechas del teclado piden la fila de la tarjeta, no la tarjeta, que puede no haberse montado.
- Al cambiar el número de columnas se crean tarjetas nuevas. Para que no parpadeen, `LastArtwork` deja ver la misma carátula a otro tamaño mientras llega la suya. No retiene ninguna imagen: vale lo que tenga ya otra vista o la caché.

## 4. El banco

`Scripts/fluidez.sh` compila, mide y deja el texto y las cifras en `build/fluidez`. `--delante` es la cifra buena: pone la ventana delante, tarda alrededor de un minuto y medio con `--corto` y no hay que tocar el Mac mientras tanto. Las demás opciones, en la cabecera del guion.

- Un reloj de la pantalla a 120 Hz cuenta los fotogramas que llegan tarde y un observador del bucle principal, cuánto dura cada vuelta y cuánta es de procesador.
- El desplazamiento son eventos de verdad enviados a la ventana. macOS no deja imitar el impulso del trackpad: el «golpe» son dedos que frenan, con una posición nueva en cada fotograma.
- **Aparcada no es delante.** Sin la app activa, el sistema no avisa del ratón y la gráfica trabaja varias veces menos. La playlist daba 8 ms/s aparcada y 388 delante.
- El ratón tiene que estar sobre la ventana, como al usarla.
- Lo de SQLite lo mide `LibraryPageCostTests`.

## 5. Qué queda, con su cifra

Son propuestas: caen en archivos que esta noche cambian otras ramas, o cambian algo que se nota.

Lo primero son las tarjetas: cada una es un `Button`, con su menú, su arrastre y su ayuda. Álbumes con la rejilla nueva, ventana aparcada, una misma tanda, en tirones (despacio / bajar / volver):

| Cómo se pulsa la tarjeta (`CardLink`, en `CardViews.swift`) | Medida | Qué se pierde |
| --- | --- | --- |
| Como ahora, un `Button` | 14 / 21 / 34 | — |
| `Button` con un `PrimitiveButtonStyle` que pulsa con `onTapGesture` | 5 / 20 / 16 | El oscurecido al pulsar |
| `onTapGesture`, con accesibilidad y foco añadidos a mano | 2 / 9 / 24 | El oscurecido al pulsar |
| `onTapGesture` a secas: el límite de este cambio | 6 / 4 / 2 | Teclado, VoiceOver y la precarga al pasar el ratón: **no vale tal cual** |

La segunda es la más segura, y el cambio es este:

```swift
// En CardLink, las dos veces: .buttonStyle(CardTapStyle()) en lugar de .buttonStyle(CardButtonStyle())
private struct CardTapStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onTapGesture { configuration.trigger() }
    }
}
```

**No está hecho** porque el archivo lo cambia esta noche otra rama y porque quita el oscurecido al pulsar. En Inicio no se notó. Antes de ponerlo hay que comprobar Intro, espacio, VoiceOver y Control por voz, y medirlo con la ventana delante.

Otra: construir el menú, el arrastre y la ayuda solo en la tarjeta señalada (`LibraryCardMenu`, `CardHelp`). Con la rejilla de antes, los impulsos bajaron de 75 / 55 a 54 / 39. Quitando todo eso, el `Button` y las carátulas se llega casi a cero: 1,6 / 2,2 en Álbumes y 0 / 0,8 en Inicio.

Lo que se ha probado y no mejora: quitar el recorte y el borde de las carátulas, descomprimirlas antes, pedirlas solo si no están, quitar el aviso de desplazamiento, y dejar los botones de la barra siempre puestos y ocultarlos.

Al abrir un álbum, los 50–75 ms hasta el primer cambio son SwiftUI montando la página entera. No hay ninguna pieza que destaque.

## 6. Sin comprobar

- **La app real**, con su biblioteca y la red. Aquí las carátulas se generan en el Mac y no hay descargas ni sincronización a la vez.
- **El trackpad de verdad**: el impulso es una imitación (apartado 4).
- **Una parada de entre 0,6 y 1,1 s sin gastar procesador**, que salió un par de veces con la ventana aparcada mientras otra app abría ventanas. No se ha investigado: el parón de un segundo lo lleva otra rama.
- En qué se va lo que queda en Inicio con la ventana delante: la muestra de esa pasada falló.
- Abrir el menú «…» con el teclado o con VoiceOver en las tres primeras décimas.
- En otro Mac o en una pantalla de 60 Hz.

## 7. Pruebas y cómo deshacerlo

- `CardGridTests` (filas, montar solo lo que se ve, llegar a una tarjeta lejana, no retener imágenes), `RestingHoverTests` y una nueva en `PageToolbarTests`, que falla si el menú se llena con el botón.
- Autotest, aparcado y con todo puesto: `pages`, `lists`, `artists`, `menu`, `selection` y `keys`, sin fallos. `nav`, sin fallos, antes del cambio del ratón.
- `c8e303e` está copiado de `fase-8-interfaz`: dos pruebas de otra parte (los saltos de la cola y la ventana de vídeo) fallaban en la base de esta rama y ahí ya estaban arregladas.
- Cada arreglo es un commit y se deshace solo con `git revert`.
