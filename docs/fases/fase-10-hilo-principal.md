# Fase 10: el hilo principal al cambiar de canción

Rama `trabajo/fase-10-hilo-principal`. Resumen corto; faltan por hacer `swift test` entero y la medida con música.

## Qué pasaba

Tras cada clic el hilo principal se paraba en tandas de 65–190 ms, y la orden de sonar esperaba.

- **Cada cambio de canción eran unos 125 pintados en dos segundos.** El fundido del título y la carátula, el símbolo de reproducir, las barritas de la fila, el recorrido de la cola y la letra los movía SwiftUI, con un envío al servidor de ventanas por fotograma.
- **Un envío se atasca cuando va pegado al anterior.** En una sesión real de 80 segundos, los que seguían a otro sin ninguno en medio tardaban 73 ms de mediana, y los que iban dos o tres después, 12–14. Una animación de SwiftUI son envíos pegados: se atascan casi todos.
- **El servidor va lento para todas las apps**, no solo para Presto: en esos 80 segundos Finder esperaba 70 ms y la barra de menús 73. Con la misma carga del Mac, en los ratos sin cambios de «Ahora suena» las esperas de todas eran de 12–25 ms; al llegar uno subían a unos 70, y seguían así varios segundos.

Lo que no está probado es qué hace el servidor en ese rato. `MenuBarAgent`, que pinta «Ahora suena» en la barra de menús, crea o quita escenas en varios de esos cambios, y en esos 80 segundos agotó 8 veces una espera suya de 0,6 s. Coincide en el tiempo, nada más. Se sabría quitando «Ahora suena» de la barra de menús (Ajustes del Sistema) y midiendo lo mismo.

## Qué se ha hecho

- Título, carátula, fila que suena, tiempos y cola cambian de golpe, como en Música. La carátula anterior se queda hasta que la nueva está lista, y la de la canción siguiente se carga antes.
- Solo se mueve el botón pulsado, y lo lleva el servidor (`PlayerButtonMotion.swift`): un envío en vez de uno por fotograma.
- La letra anterior desaparece de golpe y la nueva la aclara el servidor.
- Pasar el ratón por las filas, la línea de progreso, la estrella y las flechas cambia de golpe. El fundido de los vídeos lo lleva el servidor.
- El desplazamiento de la letra, fila a fila, y lo cantado por sílabas los mueve también el servidor (`LyricsRowMotion.swift`, `SungLayers.swift`).
- Al cambiar de canción con la letra abierta se montan 20 filas; las demás entran por debajo medio segundo después, en tandas.
- Borrar del disco una carátula rota va fuera del hilo principal. Mirar si está y leerla ya lo iban; `MainThreadWait` avisa si alguna vuelve.
- El minirreproductor sigue animándose como antes.

| Pintados en 2 s, en `UIPreview` y sin música | Antes | Ahora |
| --- | --- | --- |
| «Siguiente», sin nada abierto | 125 | 5–6 |
| Con la cola abierta | 124 | 5 |
| Con la letra abierta | 111 | 7, a veces 30 |
| Pulsar una canción en un álbum | 125 | 5–6 |
| Pausar y seguir | 91 | 1–5 |

| La letra por sílabas, dos segundos sin tocar nada | Antes | Ahora |
| --- | --- | --- |
| Pintados, la peor de tres pasadas | 102 | 4 |
| Procesador de la app, ms por segundo | 106–131 | 21–22 |
| Parada más larga al pasar de canción | 160–240 ms | 41–82 ms |

La última fila suma entre 196 y 309 ms contando todas las vueltas. Con la letra abierta, «siguiente» son 9–10 pintados, y hasta 38 la primera vez tras abrir el panel: su tope en el autotest es 14.

Cuatro de los que quedan son la línea de progreso, uno cada medio segundo. El autotest `song-paint` falla si la mediana pasa de 9 con la letra cerrada.

## Accesibilidad

Con «Reducir movimiento» no se mueven ni las flechas ni el símbolo; queda el fundido del círculo y el de la letra. Las etiquetas y los valores de los botones no cambian. No se ha probado con VoiceOver encendido.

## Para mirarlo con música

El registro dice qué capas cambian cuando los envíos van seguidos (no está en la compilación de publicación):

    /usr/bin/log show --last 10m --info --predicate 'category == "Capas"'

## El brillo extra (HDR)

El filtro del cristal del sistema lleva dentro un margen de brillo de 1,2 (`inputMaxHeadroom`), y 1,2 es justo lo que se le pide a la pantalla. No hay propiedad pública que lo quite: con `allowedDynamicRange(.standard)` el filtro sigue igual.

Cada pieza es una ventana de 5 segundos con una sola cosa dentro. Solo cuentan las que empezaron con la pantalla en 1,0.

| Qué había en la ventana | Veces que se pidió 1,2 |
| --- | --- |
| Cristal | 2 de 3 |
| Cristal con `allowedDynamicRange(.standard)` | 2 de 3 |
| Botón de cristal | 1 de 2 |
| Cristal en una ventana inactiva | 0 de 2 |
| Material normal | 0 de 3 |
| Nada | 0 de 2 |

Con cristal activo, 5 de 8; sin él, 0 de 7. Es la causa más probable, no está demostrada: en la tercera vuelta el cristal no pidió nada y no se apuntó si la ventana estaba tapada. Tampoco está probado que el brillo extra cause tirones. Falta comparar con una app de Apple con cristal. Se ha decidido no tocar filtros privados ni cambiar el cristal.

## Cómo deshacerlo

Cada parte va en su commit: `a6c08f87` (de golpe), `bdf780ab` (botón), `995349e5` (letra), `ef4bc05f` (ratón), `73fc7d0b` (movimiento de la letra) y `e04a1db6` (lo cantado). El del botón va encima del primero, y el de lo cantado, encima del movimiento.
