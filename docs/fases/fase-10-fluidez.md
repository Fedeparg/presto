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

Un **tirón** es lo que un fotograma llega tarde. Se da en milisegundos por segundo de desplazamiento: Apple da por bueno hasta 5 y por crítico a partir de 10.

Son tres tandas de la misma noche, en el mismo Mac y a 120 Hz: la de quien hizo el cambio (**H**) y las dos de quien lo revisó por su cuenta, con su propia compilación (**R1** y **R2**). Cada cifra es de una sola pasada. La última columna son otras dos pasadas de esa noche con la rama **como queda**, ya con la rejilla que no pierde el sitio (apartado 3): eso no cuesta nada que se note.

| Tirones (ms/s), antes → después | Gesto | H | R1 | R2 | Como queda |
| --- | --- | --- | --- | --- | --- |
| Playlist de 1.000 | Despacio | 168 → **2,1** | 505 → **4,4** | 468 → **5,1** | 2,1 · 2,6 |
| | Impulso, bajar | 388 → **30** | 527 → **62** | 525 → **55** | 55 · 53 |
| | Impulso, volver | 482 → **18** | 457 → **33** | 426 → **36** | 34 · 35 |
| Inicio | Despacio | 68 → **27** | 122 → **86** | 179 → **75** | 84 · 65 |
| | Impulso, bajar | 59 → **33** | 123 → **40** | 133 → **48** | 45 · 46 |
| | Impulso, volver | 127 → **46** | 150 → **51** | 152 → **53** | 50 · 48 |
| Álbumes | Despacio | 26 → **16** | 40 → **21** | 34 → **28** | 24 · 22 |
| | Impulso, bajar | 98 → **36** | 119 → **57** | 128 → **55** | 53 · 51 |
| | Impulso, volver | 80 → **41** | 107 → **54** | 109 → **52** | 53 · 53 |

Las cifras sueltas cambian mucho de una tanda a otra; la mejora sale en las tres. Al primer gesto responde en 7–24 ms, antes y después.

Abrir un álbum **no es más rápido**; lo que se acorta es la parada más larga de la app mientras se abre:

| Abrir y volver, desde el clic (ms) | H | R1 | R2 | Como queda |
| --- | --- | --- | --- | --- |
| Sin caché: contenido | 225 → 139 | 83 → 92 | 88 → 87 | 110 · 91 |
| Sin caché: la parada más larga | 165 → **77** | 135 → **81** | 136 → **78** | 81 · 80 |
| Con caché: contenido | 73 → 74 | 83 → 83 | 83 → 109 | 77 · 83 |
| Con caché: todo quieto | 209 → 116 | 724 → 711 | 644 → 709 | 710 · 710 |
| Con caché: la parada más larga | 131 → **74** | 132 → **77** | 131 → **75** | 75 · 74 |
| Volver a la rejilla: contenido | 82 → 76 | 87 → 76 | 80 → 77 | 81 · 81 |

Los 225 → 139 y los 209 → 116 de la primera tanda no se han repetido en ninguna otra: **no cuentan como mejora**.

**No llega todavía a «mantequilla»**: con impulso, las tres páginas siguen por encima de 10 ms/s, también la playlist. Solo la playlist, y despacio, se queda entre 2 y 5.

## 3. Qué se ha cambiado

### Lo que pasa por debajo del ratón al desplazarse no cuenta

`onRestingHover` (`Support/RestingHover.swift`) sustituye a `onHover` en las filas de canciones, las canciones destacadas de un artista, el botón de reproducir de las tarjetas y las flechas de las estanterías. Si la página se está moviendo, espera a que lleve 100 ms parada y señala lo que haya quedado debajo. **Con la página quieta todo es igual que antes.** Lo que sí se nota: al desplazarse ya no van apareciendo y desapareciendo los botones por el camino.

Tampoco se prepara ya para sonar cada canción por la que se pasa.

Efecto de este cambio solo, delante, en tirones (despacio / bajar / volver): playlist, 167 / 346 / 495 → 2,1 / 30 / 18; Inicio, 71 / 56 / 117 → 27 / 33 / 46; Álbumes, 15 / 54 / 51 → 16 / 36 / 41.

### El menú «…» de la barra se llena después

El sistema construye las órdenes de un menú de la barra aunque nadie lo abra, y mientras la coloca lo hacía varias veces: 95 de los 115 ms. Ahora el botón sale a la vez que la barra y sus órdenes, 300 ms después, o cuando la página deje de moverse.

- Abierto antes de tenerlas salía vacío, y ya no se rellenaba. Por eso **no se espera si se puede ir a abrir**: se llena al ponerle el ratón encima o al llegar el teclado a la barra, y desde el principio con VoiceOver o con «Control por botón».
- Hacerlas después cuesta entre 10 y 20 ms, y en una pasada costó 57.
- Con la ventana aparcada, la parada más larga pasó de 132 a 52 ms sin caché y de 121 a 72 con ella.

### La rejilla de tarjetas va por filas

`CardGrid` es una lista perezosa de filas en lugar de un `LazyVGrid`. Este hace entera la fila que entra en un fotograma; una fila que es una sola vista la adelanta el sistema (en las muestras se le ve hacerlo; cómo lo reparte no está documentado). La captura de antes y la de después son idénticas byte a byte.

- Con la ventana aparcada, en tirones (despacio / bajar / volver): 19 / 64 / 42 → 8 / 20 / 22. La peor vuelta, de 33 ms a 16.
- Las flechas del teclado piden la fila de la tarjeta, no la tarjeta, que puede no haberse montado.
- Al cambiar el número de columnas (al abrir la cola, al estrechar la ventana) las filas son otras y se crean tarjetas nuevas. El sistema no sabe seguir por donde se iba, así que lo hace la página: `GridPlace` recuerda la primera tarjeta que se ve entera y se vuelve a ella, y el teclado vuelve a la tarjeta en la que estaba. Mientras cambian las columnas, el teclado se queda sin dueño una o dos décimas de segundo.
- Para que las tarjetas nuevas no parpadeen, `LastArtwork` deja ver la misma carátula a otro tamaño mientras llega la suya. No retiene ninguna imagen: vale lo que tenga ya otra vista o la caché.

## 4. El banco

`Scripts/fluidez.sh` compila, mide y deja el texto y las cifras en `build/fluidez`. `--delante` es la cifra buena: pone la ventana delante, tarda alrededor de un minuto y medio con `--corto` y no hay que tocar el Mac mientras tanto. Las demás opciones, en la cabecera del guion.

- Un reloj de la pantalla a 120 Hz cuenta los fotogramas que llegan tarde y un observador del bucle principal, cuánto dura cada vuelta y cuánta es de procesador.
- El desplazamiento son eventos de verdad enviados a la ventana. macOS no deja imitar el impulso del trackpad: el «golpe» son dedos que frenan, con una posición nueva en cada fotograma.
- **Aparcada no es delante.** Sin la app activa, el sistema no avisa del ratón y la gráfica trabaja varias veces menos. La playlist daba 8 ms/s aparcada y 388 delante.
- El ratón tiene que estar sobre la ventana, como al usarla.
- Lo de SQLite lo mide `LibraryPageCostTests`, solo a petición: `PRESTO_MEASURE=1 swift test -c release -Xswiftc -enable-testing --filter LibraryPageCostTests`.

## 5. Qué queda, con su cifra

Son propuestas: caen en archivos que esta noche cambian otras ramas, o cambian algo que se nota.

Lo primero son las tarjetas: cada una es un `Button`, con su menú, su arrastre y su ayuda. Lo que cuesta el `Button` (`CardLink`, en `CardViews.swift`) se ve al pulsar con `onTapGesture`: con la ventana delante, Álbumes pasa de 21 / 54 / 53 a 16 / 38 / 38 (tanda de la revisión; aparcada, de 14 / 21 / 34 a 5 / 20 / 16).

**No se aplica.** Aunque se deje el `Button` y solo se le cambie el estilo, la tarjeta deja de aceptar el foco: con el teclado no se puede ni elegir ni abrir, y las flechas dejan de recorrer la rejilla. También se pierde el oscurecido al pulsar. Solo serviría algo que conserve las dos cosas.

Otra: construir el menú, el arrastre y la ayuda solo en la tarjeta señalada (`LibraryCardMenu`, `CardHelp`). Con la rejilla de antes, los impulsos bajaron de 75 / 55 a 54 / 39. Quitando todo eso, el `Button` y las carátulas se llega casi a cero: 1,6 / 2,2 en Álbumes y 0 / 0,8 en Inicio.

Lo que se ha probado y no mejora: quitar el recorte y el borde de las carátulas, descomprimirlas antes, pedirlas solo si no están, quitar el aviso de desplazamiento, y dejar los botones de la barra siempre puestos y ocultarlos.

**En Inicio, con la ventana delante**, no queda una pieza que destaque. Del tiempo en que el hilo principal trabaja:

| En qué se va | Parte |
| --- | --- |
| SwiftUI calculando y colocando las estanterías y tarjetas que entran | 28 % |
| Dibujar las capas nuevas, textos incluidos | 13 % |
| El sistema buscando qué vista hay bajo el ratón, para repartir el desplazamiento | 12 % |
| AppKit recalculando por dónde se puede arrastrar la ventana, a cada cambio de la página | 10 % |
| SwiftUI preguntando a cada zona si tiene el ratón encima | 5 % |
| Código de Presto | menos del 1 % |

Se solapan en parte, y son de una sola muestra de 14 s (`sample` frena la app: sirve para repartir, no para las cifras de tirones). Todo crece con el número de vistas de cada tarjeta, así que lleva a lo mismo de arriba: tarjetas más ligeras. Lo de arrastrar la ventana lo hace el sistema por su cuenta; Presto no lo pide en la ventana principal. No se ha cambiado nada, porque no hay un arreglo claro que no toque lo que se ve.

Al abrir un álbum, los 50–75 ms hasta el primer cambio son SwiftUI montando la página entera. No hay ninguna pieza que destaque.

**Al abrir o cerrar la cola la página se corre hasta una fila.** Las columnas cambian a media animación y las tarjetas siguen cambiando de tamaño después, así que lo de arriba ocupa otra cosa. No se acumula: abriendo y cerrando tres veces se sigue en el mismo sitio. La rejilla de antes también se corría, hasta una fila en cada ida y vuelta, según la pasada que se midió. Se probó a devolver la página a su sitio hasta que acabara la animación y quedaba clavada en un punto de la lista, pero en otro elegía otra tarjeta y algún desplazamiento posterior no surtía efecto: no se ha dejado.

## 6. Sin comprobar

- **La app real**, con su biblioteca y la red. Aquí las carátulas se generan en el Mac y no hay descargas ni sincronización a la vez.
- **El trackpad de verdad**: el impulso es una imitación (apartado 4).
- **Una parada de entre 0,6 y 1,1 s sin gastar procesador**, que salió un par de veces con la ventana aparcada mientras otra app abría ventanas. No se ha investigado: el parón de un segundo lo lleva otra rama.
- El menú «…» con VoiceOver en marcha de verdad: la prueba solo comprueba que entonces no se espera.
- Con VoiceOver, si al cambiar las columnas el cursor sigue en la misma tarjeta: la tarjeta es nueva. El foco del teclado sí vuelve.
- En otro Mac o en una pantalla de 60 Hz.

## 7. Pruebas y cómo deshacerlo

- `CardGridTests`: filas, montar solo lo que se ve, llegar con las flechas a una fila que no está, no perder ni el sitio ni el teclado al cambiar las columnas, corte por donde corte el borde a la fila de arriba, y que una carátula nueva ni parpadee ni se retenga.
- `RestingHoverTests`: el ratón con la página quieta y en marcha, también en las filas de canciones y en las tarjetas de verdad.
- `PageToolbarTests`: el menú «…» no se llena con el botón, y no se espera con el ratón encima, con el teclado en la barra ni con VoiceOver.
- Cada una falla si se quita lo que comprueba: se ha probado quitándolo.
- Autotest, aparcado y con todo puesto: `pages`, `lists`, `artists`, `menu`, `selection` y `keys`, sin fallos. `nav`, sin fallos, antes del cambio del ratón.
- `c8e303e` está copiado de `fase-8-interfaz`: dos pruebas de otra parte (los saltos de la cola y la ventana de vídeo) fallaban en la base de esta rama y ahí ya estaban arregladas.
- Cada arreglo es un commit y se deshace solo con `git revert`.
