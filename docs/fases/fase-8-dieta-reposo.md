# Fase 8 — Lo que gasta Presto delante y en reposo

Rama `trabajo/fase-8-dieta-reposo`. Parte de una comparación con la app delante, en Inicio y sin tocar nada: Presto gastaba un 19 % de un núcleo y Música un 11 % ([de dónde sale la diferencia](#frente-a-música)); detrás, Presto gasta un 0,02 %.

## Resumen

- **En Inicio el gasto es reproducir las carátulas animadas** (`AVPlayer` y el decodificador), no SwiftUI. Con ellas en marcha no se vuelve a evaluar ni la barra lateral, ni la página, ni una tarjeta. Los mismos 5 vídeos sueltos en otra ventana, sin SwiftUI, gastan lo mismo (201 frente a 194 M instr/s).
- **No se ha rebajado nada.** En Inicio en reposo no se ha encontrado nada que quitar sin que cambie lo que se ve: ahí solo hay [propuestas](#propuestas-cambian-lo-que-se-ve). Fuera del reposo queda gasto de SwiftUI que [no se ha intentado rebajar](#pendiente): la letra.
- **Música también reproduce vídeo en Inicio, pero menos de la mitad.** Eso explica casi toda la diferencia; cuántas carátulas mueve, no se ha podido mirar.
- Cuadra con lo medido antes en la app real ([carátulas animadas](fase-8-caratulas-animadas.md#memoria)): Inicio con 6 vídeos, 83 + 83 ms/s entre la app y el decodificador; con ellos apagados, 7.
- Se añade una medida repetible, con comprobaciones que fallan si algo empieza a repintarse alrededor de una animación.

## Cómo se mide

```sh
cd Packages/PrestoKit
PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=reposo swift run -c release UIPreview
```

- `PRESTO_IDLE_CASES=vista,inicio,reproductor,barras,letra` elige casos; `PRESTO_IDLE_ROUNDS` y `PRESTO_IDLE_SECONDS`, cuántas tandas y de cuánto (3 de 5 s; se da la mediana).
- Inicio sonando, las barras y la letra se repiten quitando una pieza cada vez: la barra lateral, la cápsula, la página, y estas dos juntas (`UIAutomation.removedPieces`, que solo usa la interfaz de prueba).
- Cada fila dice cuántos vídeos había en marcha.
- `PRESTO_IDLE_VARIANTS=1` mide `AVPlayer` a solas, con la canción sonando: 1, 2, 3 y 5 vídeos, y con 5, a 24 y a 15 fotogramas, a 360 y 768 px y sin capa.
- Para comparar valen las **instrucciones**; los milisegundos cambian mucho con la carga del Mac.
- La pantalla tiene que estar encendida y sin bloquear.
- La prueba entera lo pasa al final, en corto (una tanda de 3 s), solo por las comprobaciones.

Comprobaciones: en cada caso solo puede evaluarse lo que se mueve. En pausa, nada; sonando, `PlaybackLine` (el deslizador); con la letra cantando, además `LyricRow` y `SungText`. Cualquier otra vista con contador es un fallo, la cápsula y la celda de las barras incluidas. También, que ninguna carátula que no se ve siga en marcha al desplazar Inicio, y que se vea lo que gasta el decodificador. Para eso se han añadido contadores (`BodyCount`) a `RootView`, `ContentArea`, `PlayerOverlay`, `AnimatedArtwork` y las filas de la barra lateral; en la compilación de publicación solo cuentan en las pruebas (o con `PRESTO_BODY_COUNT=1`), y en la de depuración, siempre.

Sin pantalla, `IdleRepaintTests` (en `swift test`) monta la ventana con un álbum, una tarjeta con carátula animada y la barra lateral llena, y exige lo mismo sonando y en pausa:

- **Va en un proceso aparte**, así que solo cuenta su ventana y no depende de lo que hagan las demás pruebas. Tarda unos 15 s.
- Pide un tramo de 5 s limpio, en cuatro intentos. Se ha comprobado que falla si la capa del reproductor se evalúa cada 100 ms, cada 2 s o cada 4 s. Lo que se repinte más de tarde en tarde no lo ve.
- Exige que cuenten las 19 vistas que vigila: falla si se quita el contador de una.
- No cubre los vídeos en marcha ni la letra: eso, solo el autotest.

## Medidas

Interfaz de prueba, compilación de publicación, ventana de 1326×826 detrás (la prueba hace como que la app está delante), Mac muy cargado. Vídeos de mentira: HEVC a 30 fotogramas, 486×486 y 360×360. No incluye lo que gasta `WindowServer`.

| Caso | M instr/s | App, ms/s | Hilo principal, ms/s | Decodificador, ms/s |
| --- | --- | --- | --- | --- |
| Inicio, 5 carátulas en marcha, en pausa | 194 | 60 | 1,4 | 54 |
| Lo mismo, sonando | 216 | 66 | 5,8 | 52 |
| — sin la barra lateral (**6 carátulas**) | 248 | 75 | 5,9 | 67 |
| — sin la cápsula | 201 | 63 | 1,4 | 54 |
| — sin la página (sin carátulas) | 15 | 4,7 | 4,4 | — |
| — sin la cápsula ni la página | 1,6 | 0,2 | 0 | — |
| Inicio, carátulas quietas, en pausa | 1,8 | 0,3 | 0,1 | — |
| Lo mismo, sonando | 14 | 4,2 | 3,9 | — |
| Solo `AVPlayer`, 5 vídeos, sin SwiftUI | 201 | 57 | 0,8 | 58 |
| Álbum sin vídeo, en pausa | 1,7 | 0,3 | 0,1 | — |
| Álbum sin vídeo, barras de «sonando» | 15 | 4,5 | 4,2 | — |
| — sin la barra lateral | 14 | 4,4 | 4,1 | — |
| — sin la cápsula | 1,7 | 0,2 | 0 | — |
| — sin la página | 14 | 4,2 | 4,0 | — |
| — sin la cápsula ni la página | 1,6 | 0,2 | 0 | — |
| Letra cantando en el panel | 606 | 141 | 138 | — |
| — sin la barra lateral | 640 | 142 | 139 | — |
| — sin la cápsula | 526 | 138 | 133 | — |
| — sin la página | 595 | 144 | 141 | — |
| — sin la cápsula ni la página | 530 | 122 | 119 | — |
| Letra a pantalla completa | 528 | 131 | 127 | — |

Todo de la misma pasada (31-12-2026, tres tandas de 5 s). «—» es que no hay vídeo: lo que marque ahí la columna del decodificador es de otras apps. La letra varía un 10 % de una tanda a otra; diferencias menores no dicen nada.

- **En Inicio, todo es la página, y de ella los vídeos.** La cápsula sonando son unos 15 M, y la barra lateral, nada.
- **Sin la barra lateral sale más caro, y no porque ahorrara algo:** al ensancharse la página asoma una sexta carátula, y cada una cuesta unos 40 M.
- Sonando, lo único que se evalúa es `PlaybackLine` (el deslizador), 2 veces por segundo.
- Las barras de «sonando» no cuestan nada: las mueve Core Animation. Los 14 M son el deslizador, y sin la cápsula desaparecen.
- La letra se dibuja fotograma a fotograma: ahí el gasto sí es de SwiftUI (ver [el relleno de la letra](fase-8-letra-relleno.md#coste)). Seis séptimas partes siguen ahí sin cápsula ni página: son la propia letra y el suelo de la ventana.

### Frente a Música

El 19 % y el 11 % salen del banco de `trabajo/fase-7-comparativa`: **una sola pasada de cada app, y el propio banco la marcó como contaminada**. Sirven de orden de magnitud. Ese banco guarda el gasto por proceso, y con él la diferencia se entiende mejor (en % de un núcleo, un minuto delante):

| | App | Decodificador de vídeo | Total | `WindowServer`, todo el Mac |
| --- | --- | --- | --- | --- |
| Presto (ventana de 1326×826) | 8,9 | 10,4 | 19,3 | 44 |
| Música (ventana de 1512×949) | 5,9 | 4,8 | 10,7 | 23 |

- **Música también mueve vídeo en Inicio:** tiene su decodificador en marcha todo el rato.
- **Descodifica menos de la mitad que Presto (46 %), no más barato:** por cada milisegundo de decodificador, su app gasta 1,2, y la de Presto, 0,9.
- En la app real, Presto gastó unos 14 + 14 ms/s por vídeo (83 + 83 con 6). A ese precio, lo de Música equivale a **unos 3 vídeos**. Es una estimación: si los suyos son de otro tamaño, serán más o menos.
- **Cuántas carátulas mueve Música a la vez no se ha visto**, porque estas pruebas no abren otras apps. Basta con abrirla en Inicio y contarlas. Si son 2 o 3, la propuesta B la iguala; si son tantas como en Presto, sus vídeos son más ligeros y habría que mirar qué variante pide.

### Cuántos vídeos, a cuántos fotogramas y a qué resolución

`AVPlayer` a solas en otra ventana, con el reproductor de la principal sonando (≈ 14 M de la base), y **vídeos de mentira**: un color de fondo y una franja, mucho más fáciles de decodificar que los de Apple. Medido con una versión anterior del arnés; `PRESTO_IDLE_VARIANTS=1` vuelve a sacar estas filas: repetida entera con el arnés de ahora, coincide (55, 95, 131 y 213 con 1, 2, 3 y 5 vídeos; 183 a 24 fotogramas y 137 a 15; 211 y 185 a 360 y 768 px; 23 sin capa).

| Vídeos | M instr/s | App + decodificador, ms/s |
| --- | --- | --- |
| 1 | 56 | 21 + 12 |
| 2 | 94 | 31 + 22 |
| 3 | 132 | 43 + 33 |
| 5 (30 fotogramas) | 212 | 60 + 53 |
| 5 a 24 | 180 | 62 + 52 |
| 5 a 15 | 136 | 44 + 35 |
| 5 de 360 px | 211 | 62 + 55 |
| 5 de 768 px | 185 | 52 + 61 |
| 5 sin capa (no se ven) | 21 | 6,5 + 0 |

Cada vídeo suma unos 40 M instr/s, 10 ms/s en la app y 11 en el decodificador. Con estos vídeos, **la resolución no ha subido el procesador** (211 M instr/s a 360 px, 212 a 486 y 185 a 768, este con algo más en el decodificador): no se ve que haya algo que ganar pidiendo variantes más pequeñas, pero con los vídeos de Apple, que cuesta más decodificar, está sin comprobar. Tampoco cambió nada sin metadatos HDR por fotograma, con un reloj común para todos ni con la capa en 420v; esos tres casos salieron de código temporal que no está en la rama.

### Una animación de SwiftUI en la ventana

Antes se había visto que cualquier animación viva en la ventana completa costaba unos 165 M instr/s. Un rectángulo girando, según dónde se ponga (parches temporales, con el panel de la cola abierto; dos rondas alternas que coinciden en 3 M o menos):

| El rectángulo gira en… | Ventana entera | Sin la cápsula | Sin el deslizador |
| --- | --- | --- | --- |
| La raíz de la ventana, encima de todo | 189 | 132 | 155 |
| El panel lateral | 201 | 197 | 201 |
| La página | 192 | 189 | 192 |

**La cápsula solo pesa si lo que se anima cuelga de la raíz**, a su lado (unos 57 M, 34 de ellos del deslizador). Dentro del panel o de la página, que es donde se anima algo de verdad, quitarla ahorra 3 o 4 M (entre 8 y 11 en otras medidas). Una versión anterior de este documento solo lo había medido en la raíz y concluía, mal, que la cápsula se repinta durante cualquier animación.

También en la raíz, en una medida anterior: sin la barra lateral, 181; sin la página, 182; una vista mínima con solo el rectángulo, 53; la cápsula sin los botones, 174, y sin el cristal, 220 (quitarlo lo empeora).

**La letra es un caso aparte.** Alternando cuatro veces en la misma pasada, medianas de M instr/s:

| Letra en el panel | Las cuatro medidas | Mediana |
| --- | --- | --- |
| Entera | 629, 647, 638, 619 | 633 |
| Sin la cápsula | 550, 544, 559, 573 | 555 |
| Sin el deslizador | 559, 555, 583, 597 | 571 |

Con la letra cantando, la cápsula sí suma: unos 80 M, un 12 %, y unos 60 son del deslizador. De esos, 14 son lo que gasta el deslizador siempre que suena algo. **Por qué el resto no aparece con el rectángulo en el panel no se ha averiguado.** En tiempo son unos 20 ms/s: de 156 a 136 en la app.

**La barra lateral no cuesta nada por fotograma** en esta interfaz (se probó además con la lista sustituida, vacía y aislada de varias formas, siempre temporalmente). No coincide con [«El suelo» del relleno de la letra](fase-8-letra-relleno.md#el-suelo), que le daba unos 60. Aquella medida es anterior; no se ha averiguado por qué difieren.

## Descartado

- **Vídeos decodificándose fuera de la vista:** no los hay. Al bajar, al desplazar la fila y bajo la barra lateral se paran y se sueltan. La tarjeta que asoma por el borde derecho (16 % a la vista) sí se mueve, porque se ve.
- **Algo observado que cambie cada fotograma e invalide la barra lateral o la página:** no lo hay.
- **Sustituir o aislar la `List` de la barra lateral:** no ganaría nada.
- **Variantes más pequeñas, HDR, reloj común, 420v:** sin efecto apreciable con vídeos de mentira (ver arriba).
- **«Limitar a 30 fotogramas»:** los vídeos de Apple ya vienen a 24–30; no ahorra nada.

## Propuestas (cambian lo que se ve)

Sin aplicar; está por decidir. **Ninguna de las tres se ha probado como se aplicaría**; las cifras de B y C ni siquiera son de Inicio.

| | Qué cambia | Ahorro | De dónde sale la cifra |
| --- | --- | --- | --- |
| A. Dejar quietas las carátulas tras un rato sin tocar nada (p. ej. 30 s) y reanudarlas al mover el puntero o desplazar | Se quedan en el último fotograma | Casi todo: de 194 a 1,8 M instr/s y de 60 + 54 a 0,3 + 0 ms/s | Medido en Inicio en pausa, parando las carátulas con el modo de bajo consumo; el temporizador no existe |
| B. Menos vídeos a la vez (p. ej. 2) | El resto, fijas | Unos 40 M instr/s y 10 + 11 ms/s por vídeo quitado; con 2, 94 en vez de 212 | Extrapolado de `AVPlayer` a solas en otra ventana, con vídeos de mentira. La variante «solo la tarjeta bajo el puntero» no se ha medido |
| C. 15 fotogramas por segundo | Movimiento menos suave | 36 % (212 → 136); a 24, 15 % | Igual que B, con vídeos generados a esos fotogramas |

**Recomendación: la A.** Es la que más ahorra y solo se nota cuando nadie está mirando o tocando. La C es la peor: `AVPlayer` no deja poner un tope de fotogramas a una lista HLS, habría que dibujar los vídeos por nuestra cuenta.

## Pendiente

- **La letra**, el caso más caro con diferencia (unos 600 M instr/s, 140 ms/s de hilo principal). Quitar cosas de alrededor da poco: unos 80 M con toda la cápsula fuera. Lo que hay que rebajar es la propia letra.
- **Saber por qué el deslizador cuesta unos 45 M más con la letra cantando** que sin ella. Es lo único de la cápsula que merecería la pena mirar.
- **Contar las carátulas que mueve Música en Inicio**, para elegir entre las propuestas.

## Accesibilidad

No cambia nada de la interfaz. Con «Reducir movimiento», «Atenuar luces intermitentes», las imágenes animadas desactivadas en el sistema o el modo de bajo consumo, las carátulas no se mueven (`MotionPlan`), y ese gasto no existe. La propuesta A tendría que respetar lo mismo.

## Comprobado

El 31-12-2026, con la pantalla encendida y la app en segundo plano:

- **Pruebas:** 1280 con `swift test`, todas bien. Fusionada con `trabajo/fase-8-cierre`, sin conflictos, las 460 de la interfaz también.
- **Autotest, en Release:** la parte `reposo` y la prueba entera, con esta parte dentro, sin ningún fallo.

## Sin comprobar

- **La app real** con los vídeos de Apple, y lo que gasta `WindowServer` componiendo vídeo bajo cristal.
- **La subida de memoria de 53 a 67 MB en un minuto:** no se ha reproducido aquí. Una explicación posible, sin comprobar: a los 10 s se pide el vídeo entero por delante (`MotionPlayer.keepWhole`).
- El gasto del decodificador es orientativo: se suman los procesos que no estaban al abrir la app, y otras pueden abrir los suyos después.
- Con la pantalla apagada, la letra con la barra lateral oculta pareció costar el doble. Con la pantalla encendida no pasa (640 frente a 606). No se da por bueno.

## Cómo deshacerlo

Revertir los commits de la rama. Tocan la interfaz de prueba, una prueba, los contadores, lo que quita piezas de la ventana para medir y los documentos: la app no cambia de comportamiento.
