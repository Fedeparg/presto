# Fase 8 — Lo que gasta Presto delante y en reposo

Rama `trabajo/fase-8-dieta-reposo`. Parte de una comparación con la app delante, en Inicio y sin tocar nada: Presto gastaba un 19 % de un núcleo y Música un 11 % (detrás, 0,02 %).

## Resumen

- **En Inicio el gasto es reproducir las carátulas animadas** (`AVPlayer` y el decodificador), no SwiftUI. Con ellas en marcha no se vuelve a evaluar ni la barra lateral, ni la página, ni una tarjeta. Los mismos 5 vídeos sueltos en otra ventana, sin SwiftUI, gastan lo mismo (200 frente a 197 M instr/s).
- **No se ha rebajado nada**: no queda nada que quitar sin que cambie lo que se ve. Lo que queda son [propuestas](#propuestas-cambian-lo-que-se-ve).
- Cuadra con lo medido antes en la app real ([carátulas animadas](fase-8-caratulas-animadas.md#memoria)): Inicio con 6 vídeos, 83 + 83 ms/s entre la app y el decodificador; con ellos apagados, 7.
- Se añade una medida repetible, con comprobaciones que fallan si algo empieza a repintarse alrededor de una animación.

## Cómo se mide

```sh
cd Packages/PrestoKit
PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=reposo swift run -c release UIPreview
```

- `PRESTO_IDLE_CASES=vista,inicio,reproductor,barras,letra` elige casos; `PRESTO_IDLE_ROUNDS` y `PRESTO_IDLE_SECONDS`, cuántas tandas y de cuánto (3 de 5 s; se da la mediana).
- `PRESTO_IDLE_VARIANTS=1` mide `AVPlayer` a solas con 1, 2, 3 y 5 vídeos, y con 5 a 24 y a 15 fotogramas.
- Para comparar valen las **instrucciones**; los milisegundos cambian mucho con la carga del Mac.
- La pantalla tiene que estar encendida y sin bloquear.
- La prueba entera lo pasa al final, en corto (una tanda de 3 s), solo por las comprobaciones.

Comprobaciones: con carátulas, barras de «sonando» o letra en marcha, cero evaluaciones de la barra lateral, de la página y de las tarjetas; con las carátulas quietas y en pausa, cero de cualquier vista contada; y ninguna carátula que no se ve sigue en marcha al desplazar Inicio. Para eso se han añadido contadores (`BodyCount`) a `RootView`, `ContentArea`, `PlayerOverlay`, `AnimatedArtwork` y las filas de la barra lateral; fuera de las pruebas no cuentan.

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

`AVPlayer` a solas, con el reproductor de la ventana principal sonando (≈ 14 M de la base).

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

Cada vídeo suma unos 40 M instr/s, 10 ms/s en la app y 11 en el decodificador. **La resolución no cambia el procesador** (sí la memoria del decodificador), así que no hay nada que ganar pidiendo variantes más pequeñas. Tampoco cambia nada sin metadatos HDR por fotograma, con un reloj común para todos, ni con la capa en 420v.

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

## Descartado

- **Vídeos decodificándose fuera de la vista:** no los hay. Al bajar, al desplazar la fila y bajo la barra lateral se paran y se sueltan. La tarjeta que asoma por el borde derecho (16 % a la vista) sí se mueve, porque se ve.
- **Algo observado que cambie cada fotograma e invalide la barra lateral o la página:** no lo hay.
- **Sustituir o aislar la `List` de la barra lateral:** no ganaría nada.
- **Variantes más pequeñas, HDR, reloj común, 420v:** sin efecto (tabla de arriba).
- **«Limitar a 30 fotogramas»:** los vídeos de Apple ya vienen a 24–30; no ahorra nada.

## Propuestas (cambian lo que se ve)

Sin aplicar; decide el dueño.

| | Qué cambia | Ahorro medido en Inicio con 5 vídeos |
| --- | --- | --- |
| A. Dejar quietas las carátulas tras un rato sin tocar nada (p. ej. 30 s) y reanudarlas al mover el puntero o desplazar | Se quedan en el último fotograma | Casi todo: de 197 a 1,8 M instr/s y de 59 + 54 a 0,3 + 0 ms/s |
| B. Menos vídeos a la vez (p. ej. 2, o solo la tarjeta bajo el puntero) | El resto, fijas | Unos 40 M instr/s y 10 + 11 ms/s por vídeo quitado; con 2, 94 en vez de 212 |
| C. 15 fotogramas por segundo | Movimiento menos suave | 36 % (212 → 136); a 24, 15 % |

**Recomendación: la A.** Es la que más ahorra y solo se nota cuando nadie está mirando o tocando. La C es la peor: `AVPlayer` no deja poner un tope de fotogramas a una lista HLS, habría que dibujar los vídeos por nuestra cuenta.

## Accesibilidad

No cambia nada de la interfaz. Con «Reducir movimiento», «Atenuar luces intermitentes», las imágenes animadas desactivadas en el sistema o el modo de bajo consumo, las carátulas no se mueven (`MotionPlan`), y ese gasto no existe. La propuesta A tendría que respetar lo mismo.

## Sin comprobar

- **La app real** con los vídeos de Apple, y lo que gasta `WindowServer` componiendo vídeo bajo cristal. La parte de Música no se ha vuelto a medir.
- **La subida de memoria de 53 a 67 MB en un minuto:** no se ha reproducido aquí. Una explicación posible, sin comprobar: a los 10 s se pide el vídeo entero por delante (`MotionPlayer.keepWhole`).
- El gasto del decodificador es orientativo: se suman los procesos que no estaban al empezar, y otras apps pueden abrir los suyos.
- **Las versiones finales de las comprobaciones se pasaron con la pantalla ya apagada**, y la prueba entera no se ha pasado con esta parte dentro. Queda pendiente, con la pantalla encendida: `PRESTO_SELFTEST=1 swift run -c release UIPreview`.
- Con la pantalla apagada, la letra con la barra lateral oculta pareció costar el doble (≈ 1000 frente a 500 M instr/s). Con la pantalla encendida no pasaba (612 frente a 655). No se da por bueno.

## Cómo deshacerlo

Revertir los commits de la rama. Solo tocan la interfaz de prueba, los contadores y este documento: la app no cambia de comportamiento.
