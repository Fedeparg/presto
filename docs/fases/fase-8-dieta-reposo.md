# Fase 8 — Lo que gasta Presto delante y en reposo

Rama `trabajo/fase-8-dieta-reposo`. Parte de una comparación con la app delante, en Inicio y sin tocar nada: Presto gastaba un 19 % de un núcleo y Música un 11 % (detrás, 0,02 %).

## Resumen

- **En Inicio el gasto es reproducir las carátulas animadas** (`AVPlayer` y el decodificador), no SwiftUI. Con ellas en marcha no se vuelve a evaluar ni la barra lateral, ni la página, ni una tarjeta. Los mismos 5 vídeos sueltos en otra ventana, sin SwiftUI, gastan lo mismo (200 frente a 197 M instr/s).
- **No se ha rebajado nada.** En Inicio en reposo no se ha encontrado nada que quitar sin que cambie lo que se ve: ahí solo hay [propuestas](#propuestas-cambian-lo-que-se-ve). Fuera del reposo queda gasto de SwiftUI que [no se ha intentado rebajar](#pendiente): la cápsula y su deslizador mientras algo se anima, y la letra.
- Cuadra con lo medido antes en la app real ([carátulas animadas](fase-8-caratulas-animadas.md#memoria)): Inicio con 6 vídeos, 83 + 83 ms/s entre la app y el decodificador; con ellos apagados, 7.
- Se añade una medida repetible, con comprobaciones que fallan si algo empieza a repintarse alrededor de una animación.

## Cómo se mide

```sh
cd Packages/PrestoKit
PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=reposo swift run -c release UIPreview
```

- `PRESTO_IDLE_CASES=vista,inicio,reproductor,barras,letra` elige casos; `PRESTO_IDLE_ROUNDS` y `PRESTO_IDLE_SECONDS`, cuántas tandas y de cuánto (3 de 5 s; se da la mediana).
- `PRESTO_IDLE_VARIANTS=1` mide `AVPlayer` a solas, con la canción sonando: 1, 2, 3 y 5 vídeos, y con 5, a 24 y a 15 fotogramas, a 360 y 768 px y sin capa.
- Para comparar valen las **instrucciones**; los milisegundos cambian mucho con la carga del Mac.
- La pantalla tiene que estar encendida y sin bloquear.
- La prueba entera lo pasa al final, en corto (una tanda de 3 s), solo por las comprobaciones.

Comprobaciones: en cada caso solo puede evaluarse lo que se mueve. En pausa, nada; sonando, `PlaybackLine` (el deslizador); con la letra cantando, además `LyricRow` y `SungText`. Cualquier otra vista con contador es un fallo, la cápsula y la celda de las barras incluidas. También, que ninguna carátula que no se ve siga en marcha al desplazar Inicio. Para eso se han añadido contadores (`BodyCount`) a `RootView`, `ContentArea`, `PlayerOverlay`, `AnimatedArtwork` y las filas de la barra lateral; en la compilación de publicación solo cuentan en las pruebas (o con `PRESTO_BODY_COUNT=1`), y en la de depuración, siempre.

Sin pantalla, `IdleRepaintTests` (en `swift test`) monta la ventana con un álbum y una canción y exige lo mismo sonando y en pausa. Se ha comprobado que falla si la capa del reproductor o la barra lateral se evalúan 10 veces por segundo. No cubre las carátulas animadas ni la letra: eso, solo el autotest.

## Medidas

Interfaz de prueba, compilación de publicación, ventana de 1326×826 detrás (la prueba hace como que la app está delante), Mac muy cargado. Vídeos de mentira: HEVC a 30 fotogramas, 486×486 y 360×360. No incluye lo que gasta `WindowServer`.

| Caso | M instr/s | App, ms/s | Hilo principal, ms/s | Decodificador, ms/s |
| --- | --- | --- | --- | --- |
| Inicio, 5 carátulas en marcha, en pausa | 197 | 59 | 0,9 | 54 |
| Lo mismo, sonando | 212 | 63 | 4,8 | 56 |
| Inicio, carátulas quietas, en pausa | 1,8 | 0,3 | 0,1 | 0 |
| Lo mismo, sonando | 14 | 3,9 | 3,7 | 0 |
| Solo `AVPlayer`, 5 vídeos, sin SwiftUI | 200 | 60 | 0,7 | 54 |
| Álbum sin vídeo, en pausa | 1,8 | 0,3 | 0,1 | 0 |
| Álbum sin vídeo, barras de «sonando» | 14 | 4,6 | 4,3 | 0 |
| Letra cantando en el panel | 655 | 168 | 162 | 0 |
| Lo mismo, sin la barra lateral | 612 | 159 | 155 | 0 |

- Sonando, lo único que se evalúa es `PlaybackLine` (el deslizador), 2 veces por segundo.
- Las barras de «sonando» no cuestan nada: las mueve Core Animation. Los 14 M son el deslizador.
- La letra se dibuja fotograma a fotograma: ahí el gasto sí es de SwiftUI (ver [el relleno de la letra](fase-8-letra-relleno.md#coste)).

### Cuántos vídeos, a cuántos fotogramas y a qué resolución

`AVPlayer` a solas en otra ventana, con el reproductor de la principal sonando (≈ 14 M de la base), y **vídeos de mentira**: un color de fondo y una franja, mucho más fáciles de decodificar que los de Apple. Medido con una versión anterior del arnés; `PRESTO_IDLE_VARIANTS=1` vuelve a sacar estas filas (los casos de 360 y 768 px y «sin capa» se han devuelto a la rama después y no se han vuelto a ejecutar).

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

Antes se había visto que cualquier animación viva en la ventana completa costaba unos 165 M instr/s. Con un rectángulo girando y quitando piezas (parches temporales, no están en el código):

| Ventana | M instr/s |
| --- | --- |
| Entera | 181–183 |
| Sin la barra lateral | 181 |
| Sin la página | 182 |
| Sin la cápsula del reproductor | 120 |
| Sin la página ni la cápsula | 119 |
| Una vista mínima con solo el rectángulo | 53 |
| Cápsula sin el deslizador | 147 |
| Cápsula sin los botones | 174 |
| Cápsula sin el cristal | 220 |

**La barra lateral no cuesta nada por fotograma** en esta interfaz (se probó además con la lista sustituida, vacía y aislada de varias formas, siempre temporalmente). Lo que pesa es la cápsula, unos 63 M, y dentro de ella el deslizador, unos 36. Quitar el cristal lo empeora. Esto solo importa mientras SwiftUI anima algo (la letra, un indicador de carga), no en Inicio en reposo.

No coincide con [«El suelo» del relleno de la letra](fase-8-letra-relleno.md#el-suelo), que daba unos 60 a la `List` de la barra lateral y 18 a la cápsula. Aquella medida es anterior; no se ha averiguado por qué difieren (la interfaz ha cambiado desde entonces).

## Descartado

- **Vídeos decodificándose fuera de la vista:** no los hay. Al bajar, al desplazar la fila y bajo la barra lateral se paran y se sueltan. La tarjeta que asoma por el borde derecho (16 % a la vista) sí se mueve, porque se ve.
- **Algo observado que cambie cada fotograma e invalide la barra lateral o la página:** no lo hay.
- **Sustituir o aislar la `List` de la barra lateral:** no ganaría nada.
- **Variantes más pequeñas, HDR, reloj común, 420v:** sin efecto apreciable con vídeos de mentira (ver arriba).
- **«Limitar a 30 fotogramas»:** los vídeos de Apple ya vienen a 24–30; no ahorra nada.

## Propuestas (cambian lo que se ve)

Sin aplicar; decide el dueño. **Ninguna de las tres se ha probado como se aplicaría**; las cifras de B y C ni siquiera son de Inicio.

| | Qué cambia | Ahorro | De dónde sale la cifra |
| --- | --- | --- | --- |
| A. Dejar quietas las carátulas tras un rato sin tocar nada (p. ej. 30 s) y reanudarlas al mover el puntero o desplazar | Se quedan en el último fotograma | Casi todo: de 197 a 1,8 M instr/s y de 59 + 54 a 0,3 + 0 ms/s | Medido en Inicio en pausa, parando las carátulas con el modo de bajo consumo; el temporizador no existe |
| B. Menos vídeos a la vez (p. ej. 2) | El resto, fijas | Unos 40 M instr/s y 10 + 11 ms/s por vídeo quitado; con 2, 94 en vez de 212 | Extrapolado de `AVPlayer` a solas en otra ventana, con vídeos de mentira. La variante «solo la tarjeta bajo el puntero» no se ha medido |
| C. 15 fotogramas por segundo | Movimiento menos suave | 36 % (212 → 136); a 24, 15 % | Igual que B, con vídeos generados a esos fotogramas |

**Recomendación: la A.** Es la que más ahorra y solo se nota cuando nadie está mirando o tocando. La C es la peor: `AVPlayer` no deja poner un tope de fotogramas a una lista HLS, habría que dibujar los vídeos por nuestra cuenta.

## Pendiente

- **El desglose por caso está a medias.** El arnés solo sabe quitar la barra lateral, y solo en Inicio sonando, las barras y la letra (no en Inicio en pausa ni con las carátulas quietas). «Sin la cápsula» y «sin la página» solo se midieron sobre un rectángulo girando, con parches que no están en la rama.
- **La letra**, el caso más caro con diferencia (655 M instr/s, 162 ms/s de hilo principal), no tiene desglose de cápsula ni de página.
- **La cápsula (~63 M) y su deslizador (~36 M)** repintan durante cualquier animación de SwiftUI. No se ha intentado rebajarlos.

## Accesibilidad

No cambia nada de la interfaz. Con «Reducir movimiento», «Atenuar luces intermitentes», las imágenes animadas desactivadas en el sistema o el modo de bajo consumo, las carátulas no se mueven (`MotionPlan`), y ese gasto no existe. La propuesta A tendría que respetar lo mismo.

## Sin comprobar

- **La app real** con los vídeos de Apple, y lo que gasta `WindowServer` componiendo vídeo bajo cristal. La parte de Música no se ha vuelto a medir.
- **La subida de memoria de 53 a 67 MB en un minuto:** no se ha reproducido aquí. Una explicación posible, sin comprobar: a los 10 s se pide el vídeo entero por delante (`MotionPlayer.keepWhole`).
- El gasto del decodificador es orientativo: se suman los procesos que no estaban al empezar, y otras apps pueden abrir los suyos.
- **Las comprobaciones de «solo lo que se mueve» no se han ejecutado en el autotest** (ni el rebobinado, la de que la barra lateral se oculta o los casos añadidos de `AVPlayer`): la pantalla estaba apagada. Compilan, y los recuentos de la última pasada las habrían cumplido. Con la pantalla encendida: `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=reposo swift run -c release UIPreview` y la entera, `PRESTO_SELFTEST=1 swift run -c release UIPreview`, que no se ha pasado nunca con esta parte dentro.
- Con la pantalla apagada, la letra con la barra lateral oculta pareció costar el doble (≈ 1000 frente a 500 M instr/s). Con la pantalla encendida no pasaba (612 frente a 655). No se da por bueno.

## Cómo deshacerlo

Revertir los commits de la rama. Tocan la interfaz de prueba, una prueba, los contadores y los documentos: la app no cambia de comportamiento.
