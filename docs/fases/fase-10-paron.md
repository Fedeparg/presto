# Fase 10: la ventana ya no se queda parada un segundo al cambiar de canción

Rama `trabajo/fase-10-paron`. Con la cola abierta, cuando la música pasaba sola a la siguiente, la ventana se quedaba parada alrededor de un segundo. La fase 9 encontró buena parte de la explicación ([fase-9-prueba-real.md](fase-9-prueba-real.md)), pero lo que lo resolvía cambiaba lo que se ve. Aquí está el resto de la explicación y un arreglo que no cambia nada a la vista.

## La causa

Hacen falta dos cosas a la vez:

1. **Al cambiar de canción, el servidor de ventanas de macOS va lento** uno o dos segundos. Es lo que midió la fase 9 con un programa aparte, y no depende de Presto.
2. **AppKit vuelve a calcular por qué zona se arrastra la ventana, y se la manda.** Lo siguiente que se pinta queda a la espera de que el servidor conteste.

Lo que faltaba era por qué ocurre lo segundo si la lista de la cola empieza muy por debajo de la barra de título. Está visto desensamblando AppKit y SwiftUI (macOS 27.3) y contando las llamadas:

- `RootView` esconde el fondo de la barra de herramientas, y eso hace transparente la barra de título. Entonces AppKit pregunta también a lo que hay debajo.
- SwiftUI contesta por el contenido entero de cada lista y de cada `ScrollView`, no solo por la franja de la barra. Cada fila de la cola queda marcada como que cuenta para mover la ventana.
- Al pasar de canción, la lista quita una fila marcada. AppKit recalcula la zona y manda cinco propiedades al servidor **sin mirar si ha cambiado algo**. No cambia nunca.

## El arreglo

`steadyDragRegion()` (`PrestoUI/Support/SteadyDragRegion.swift`) es un `contentShape(Rectangle())`, que es API pública. Con una forma propia, SwiftUI da ese rectángulo y no pregunta por lo de dentro, así que las filas no se marcan. Está puesto en tres sitios:

- **la lista de la cola**, también la del minirreproductor;
- **la letra**, también la del minirreproductor;
- **la página**: viendo el álbum que suena, pasar de canción hacía lo mismo.

**La zona por la que se arrastra la ventana es idéntica**, comparada rectángulo a rectángulo con y sin el arreglo en 18 situaciones: Inicio, un álbum y las canciones, quietos y desplazados; la cola y la letra, abiertas y cerradas; y el minirreproductor.

## Medidas con música de verdad

El peor parón de cada cambio de canción, en milisegundos. El Mac en silencio, Música cerrada y nadie usándolo. El antes y el después son la misma compilación, con el arreglo encendido o apagado por una variable que no está en el código final.

| Situación | Antes | Después |
| --- | --- | --- |
| Cola abierta, Presto detrás de otras apps | 1144, 1023 · 1300, 1001 | 198, 148 · 163, 163 |
| Cola sin abrir, Presto detrás | 135, 159 | 144, 154 |
| Cola abierta, Presto delante | 326, 326 | 164, 306 |
| Letra abierta, Presto detrás | 997, 881 | 166, **1704** |

Son dos cambios de canción por pasada; el punto separa pasadas. En la segunda de la cola se midió primero el después, por si el orden influía.

Con el arreglo, la cola abierta queda como si no estuviera abierta. **Con la letra abierta el parón sigue** (ver «Lo que queda»).

**No se llega a los 100 ms que se buscaban.** Durante ese segundo, cada vez que la app pinta tarda unos 100–150 ms, con cola o sin ella. Las pilas dicen que es el envío de lo pintado al servidor, que no lo recoge antes. Lo único que lo bajaría desde Presto es pintar menos veces en ese momento, es decir, quitar las animaciones del cambio de canción.

### Las medidas de antes estaban contaminadas

`Scripts/queue-check.sh` abre la app con una carpeta de datos nueva, así que en cada pasada estaba haciendo la primera lectura de la biblioteca. Su aviso en la barra de herramientas («Canciones: 1200 de 3050») cambia de ancho, y eso también recalcula la zona de arrastre. Así, con el arreglo puesto, todavía salían parones de 418, 533 y hasta 1074 ms, y este último sin abrir la cola.

Todo lo de la tabla de arriba está medido con la biblioteca ya leída. Las tablas de la fase 9 salieron del mismo guion, así que es probable que lleven parte de esto. El guion explica ahora cómo evitarlo.

## Contado sin música

En `UIPreview`, por cada cambio de canción: veces que se recalcula la zona y cosas que se mandan al servidor.

| Situación | Antes | Después |
| --- | --- | --- |
| Cola abierta | 1 y 5 | 0 y 0 |
| Letra abierta | 2 y 10 | 1 y 5 |
| Viendo el álbum que suena | entre 0 y 0, y 2 y 10 | 0 y 0 |
| Cola en el minirreproductor | 1 y 5 | 0 y 0 |
| Letra en el minirreproductor | 1 y 5, una de cada cuatro veces | 0 y 0 |
| Sin paneles, o viendo las canciones de la biblioteca | 0 y 0 | 0 y 0 |

Lo comprueba `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=drag-region swift run -c release UIPreview`, que falla sin el arreglo. Para contar se cuelga de dos métodos privados de AppKit: eso está solo en `UIPreview`, la app no los toca, y si un macOS futuro los quita, la prueba se salta y lo dice.

## Lo que queda

- **La letra abierta todavía para la ventana.** La de cada canción es una vista nueva que llega hasta debajo de la barra de título, y AppKit recalcula la zona siempre que se añade una vista ahí. El arreglo quita el recálculo de la que se va, no el de la que llega. Los 166 ms son de un cambio en el que no se recalculó nada; los 1704, de uno en el que sí. Evitarlo cambia lo que se ve, así que no se ha tocado. Hay dos opciones, sin probar:
  - que la letra empiece por debajo de la barra de título: dejaría de verse pasar por detrás de ella;
  - usar la misma lista para todas las canciones: la letra nueva entraría de golpe, sin el fundido de ahora.
- **La primera lectura de la biblioteca** puede parar la ventana, por el aviso de la barra de herramientas. Solo ocurre la primera vez que se abre la app. Un ancho fijo para ese texto lo evitaría en buena parte; no se ha hecho ni probado.
- **Medio segundo, una vez por sesión, al mover la posición de una canción.** Es otra causa: al confirmar el salto, `MusicKitBackend.entryNames` hace que MediaPlayer cargue la biblioteca del sistema en el hilo principal (entre 499 y 687 ms en las pasadas de hoy). No es el cambio de canción, y no se ha tocado.
- **Presto delante** solo se ha medido en una pasada de cada. Los 306 ms que quedan son de otra cosa: no hubo ningún recálculo, y a la vez otros hilos estaban con los fotogramas de las carátulas animadas.

## Cómo deshacerlo

Quitar `steadyDragRegion()` de los tres sitios. No hay nada más que dependa de ello.

## Comprobado

- El autotest de `UIPreview`, sin fallos en las partes `drag-region`, `player`, `sidebar`, `mini`, `queue-drag`, `lyrics` y `panel`.
- `swift test` entero, dos veces: solo falla «La línea de tiempo solo avanza si la ventana se ve», que no tiene que ver con esto. Ya está corregida en `c8e303e`, posterior a la base de esta rama; con ese archivo de pruebas, aquí también pasa.
