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
- El minirreproductor sigue animándose como antes.

| Pintados en 2 s, en `UIPreview` y sin música | Antes | Ahora |
| --- | --- | --- |
| «Siguiente», sin nada abierto | 125 | 5–6 |
| Con la cola abierta | 124 | 5 |
| Con la letra abierta | 111 | 7, a veces 30 |
| Pulsar una canción en un álbum | 125 | 5–6 |
| Pausar y seguir | 91 | 1–5 |

Cuatro de los que quedan son la línea de progreso, uno cada medio segundo. El autotest `song-paint` falla si la mediana pasa de 9.

## Accesibilidad

Con «Reducir movimiento» no se mueven ni las flechas ni el símbolo; queda el fundido del círculo y el de la letra. Las etiquetas y los valores de los botones no cambian. No se ha probado con VoiceOver encendido.

## Cómo deshacerlo

Cada parte va en su commit: `a6c08f87` (de golpe), `bdf780ab` (botón) y `995349e5` (letra). El del botón va encima del primero.
