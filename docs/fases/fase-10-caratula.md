# Fase 10 — La carátula que seguía cargando con la canción sonando

Rama `trabajo/fase-10-caratula`, desde `9213a05`. Probado con reproductores de mentira y con `UIPreview`. **No se ha abierto la app real ni ha sonado nada.** Las cifras de la app real salen de informes de `Scripts/queue-check.sh` guardados en la fase 9.

## Qué pasaba

El motor avisa a tiempo. **Lo que llegaba tarde era la salida del indicador.**

La carátula se cubría con un velo al pulsar, y a los 250 ms salía encima una rueda. Al sonar, el velo se iba con un fundido, y la rueda seguía girando debajo hasta que acababa. Medido en la cápsula, desde que se pulsa:

| La canción suena a los | Sale la rueda | Se va la rueda | Girando con la canción sonando |
| --- | --- | --- | --- |
| 101 ms | 271 ms | 877 ms | 606 ms, y **sale cuando ya suena** |
| 283 ms | 326 ms | 1.154 ms | 828 ms, y sale cuando ya suena |
| 304 ms | 259 ms | 1.125 ms | 821 ms |
| 702 ms | 259 ms | 1.526 ms | 825 ms |
| 1.301 ms | 261 ms | 2.128 ms | 828 ms |

- **La salida animada lo alargaba ocho décimas,** siempre.
- **La espera de 250 ms no se cancelaba al sonar:** el velo seguía montado mientras se fundía y su cuenta acababa entonces. «Siguiente» tarda unos 250 ms con música real, así que era el caso peor y el más normal.

### Lo que se ha descartado

| Sospecha | Resultado |
| --- | --- |
| El motor tarda en saber que suena | No. En las 115 cargas de los informes guardados, el motor lo dice de mediana 104 ms **antes** del origen que da el reloj ya asentado. Con el servicio de mentira, entre 15 y 105 ms después del sonido |
| Algún camino no apaga `isLoading` hasta el siguiente cambio de estado | No se ha encontrado. Recorridos: clic, siguiente, anterior, fila de la cola, tarjeta, saltar mientras carga, pausar y reanudar mientras carga (`LoadingEndTests`) |
| La orden de sonar vuelve más tarde que el sonido, y hasta entonces no se vigila el reloj | Solo con otra orden mientras carga, y con el servicio de mentira, que vuelve a cargar entera la canción. Al mover la barra, 415 ms; al pausar y reanudar, 515 ms: no llega a los 2 s, no se ve nada girando y la posición sale medio segundo tarde y ya en su sitio. Con varias «siguiente» seguidas, más: está [abajo](#sin-comprobar) |

En unas pocas primeras canciones el retraso llegó a 0,5–2,2 s. En esas pasadas el hilo principal estaba parado hasta un segundo seguido; de eso se ocupa `trabajo/fase-10-paron`.

### Y un fallo que ha salido al mirarlo

Al pausar una canción mientras cargaba y reanudarla, la posición avanzaba en silencio (0,8 s en la prueba) y volvía atrás al sonar. `PlayerCoordinator` recuerda ahora si lo que enseña hay que cargarlo al reanudar (`unheard`). Pasaba también en otros tres casos en los que el motor pone una cola nueva:

- **Lista de varias canciones acabada:** vuelve la primera, y se marca.
- **Lista de una sola canción acabada:** no se marcaba, porque la canción de la barra es la misma. Además la barra se quedaba en el final en vez de volver al principio. Lo encontró la revisión.
- **Servicio de audio caído, u otro fallo, con la canción empezada:** tampoco se marcaba. Se sabe por `lastError`, sin tocar `Engine`. Si `trabajo/fase-10-errores` se fusiona, deja de haber `lastError` cuando macOS cierra el servicio **en pausa**, y en ese caso volverá a pasar: haría falta que el motor dijera que no tiene cola puesta.

## Qué se ve ahora

| Momento | Cápsula y minirreproductor |
| --- | --- |
| Recién pulsada | La carátula y el título nuevos, en el acto y sin nada encima. La posición, quieta |
| Más de 2 s esperando | Una rueda pequeña del sistema a la derecha del título (en la cápsula, al lado del «…»). No tapa la carátula |
| Suena | La rueda se va en el acto, sin fundido, y la posición empieza a andar |

- **Por qué así.** La guía de uso de Música para Mac no dice qué enseña mientras carga una canción, y no se ha abierto Música para mirarlo: **que se parezca es una suposición.** Lo que sí es público es la guía de diseño de Apple. Pide enseñar algo [cuanto antes](https://developer.apple.com/design/human-interface-guidelines/loading) y un indicador del sistema solo si la espera es de más de un momento, [siempre en el mismo sitio](https://developer.apple.com/design/human-interface-guidelines/progress-indicators) y sin la palabra «cargando», que no aporta nada. Y [no animar](https://developer.apple.com/design/human-interface-guidelines/motion) lo que se hace a menudo, como cambiar de canción.
- **Por qué 2 s y no 1,5.** De esas 115 cargas, 87 pasan de 250 ms, 11 de 1,5 s y 3 de 2 s. La primera canción tras abrir la app tarda hasta 1,5 s: con ese plazo, la señal saldría para irse. Se cambia en `LoadingPatience.standard`.
- **En el minirreproductor la rueda sale al final de la línea del título,** que no se mueve. Con el título centrado de antes de la fase 10 se movía 8 puntos.
- **La espera es una sola** de la tarjeta pulsada a su primera canción, y al pasar varias seguidas.

## Accesibilidad

- **VoiceOver:** la canción sigue diciendo «Cargando» hasta que suena, también en el minirreproductor, que antes no decía cómo estaba. El indicador no es un elemento aparte. No se anuncia solo: hay que estar en la canción.
- **Reducir movimiento:** la rueda sale sin animación. Gira también con ese ajuste, como todas las del sistema.

## Pruebas

- `LoadingSignTests` (interfaz) y `LoadingEndTests` (motor de verdad, servicio de mentira). Contra el código de antes fallan. La lista de una sola canción y el servicio caído están en `PlayerCoordinatorTests`. Ninguna espera los 2 s de verdad: la espera se inyecta.
- El autotest hace los tres momentos con las animaciones puestas (`longWait`, en la parte `player`) y saca una captura de cada uno: `carga-1-recien-pulsada`, `carga-2-espera-larga` y `carga-3-sonando`.

- **`swift test` entero,** con `main` fusionado: 2.291 pruebas, todas pasan.
- **Autotest, parte `player`:** sin fallos, antes de los arreglos de la revisión; no se ha repetido después. Dos cosas piden la app delante y no se prueban en segundo plano: los atajos y elegir las órdenes del menú.

## Sin comprobar

- **Varias «siguiente» seguidas, con el servicio de verdad.** Con el de mentira se queda en «cargando» con la canción ya sonando: hasta 0,37 s con cuatro pulsaciones, 0,72 con cinco y 1,31 con seis (el peor caso, pulsando cada 350 ms, y cada 430 con seis). El motor espera a que vuelva la última orden, que tarda una carga entera (1,3 s), y este servicio ya suena por las anteriores. Como la espera es una sola, puede pasar de 2 s y **ahí la rueda gira con la canción sonando**. Si el servicio de verdad hace lo mismo, se arregla en `Engine`, que aquí no se ha tocado.
- Con música de verdad: que la rueda no salga en un uso normal, y cómo se ve con una conexión lenta.
- Con el hilo principal parado no se puede quitar nada de la pantalla. Si el parón coincide con una espera de más de 2 s, la rueda seguirá girando hasta que acabe.
- VoiceOver no se ha oído; se ha leído lo que recibe.

## Deshacer

Cada cosa va en su commit: la posición quieta, la cápsula, el minirreproductor y el autotest. El motor (`Engine`) no se ha tocado.
