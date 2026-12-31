# Fase 8 — Fundido entre canciones

Rama `trabajo/fase-8-fundido`, sobre `9c86002`. Sustituye al experimento `experimento/fase-8-fundido`, del que se queda la llamada al reproductor y se tiran las variables de entorno y el guion de escucha.

**Lo que suena lo comprobó el experimento, una sola vez y con el Mac en silencio.** En esta rama no se ha reproducido nada: el motor está probado con un reproductor de mentira y la pantalla, con `UIPreview`.

---

## 1. Qué hay

En Ajustes, sección «Reproducción»:

| Control | Preferencia | Por defecto |
| --- | --- | --- |
| Fundido entre canciones | `playback.crossfade` | Apagado |
| Duración, de 1 a 12 segundos enteros | `playback.crossfade.seconds` | 6 |

- Con el fundido apagado, el deslizador se ve desactivado con la duración que tendría.
- Debajo, una nota: es experimental, depende de una función no documentada, y desde cuándo valen los cambios.
- Si el sistema no tiene la función, la sección no existe y no se llama a nada. La preferencia guardada se conserva.
- Los Ajustes se abren a 860 puntos de alto con la sección y a 700 sin ella. El contenido mide 848,5 en español y 834,5 en inglés, así que se ve entero al 100 %.
- Si la pantalla tiene menos altura libre, la ventana se abre con la que haya y el resto se alcanza desplazando. El sistema no lo hace solo: con `defaultSize` la abría a 860 igualmente, con el final por debajo del borde. Ahora la mide `defaultWindowPlacement`, de SwiftUI.

## 2. La función de Apple

`ApplicationMusicPlayer.transition` está marcada como no disponible en macOS. El objeto que MusicKit usa por debajo sí la tiene:
`MusicKit_SoftLinking_MPMusicPlayerController.applicationMusicPlayer`, función `setApplicationMusicPlayerTransitionType:withDuration:` (tipo 1, fundido; tipo 0, ninguno; de 1 a 12 segundos).

Pedirlo en `MPMusicPlayerController.applicationQueuePlayer`, el objeto de `RelativeVolumeControl`, no hace nada: es otra instancia, con su propia conexión.

`CrossfadeControl.isAvailable` mira que existan la clase, la forma de llegar al reproductor y la función, **y que la función reciba los mismos parámetros**. Con otros, llamarla leería memoria que no es. Preguntarlo no crea el reproductor ni arranca el servicio de audio. En macOS 27.3.1 (26C91), la función existe.

## 3. Cuándo se aplica un cambio

**En la siguiente cola nueva, no en la siguiente canción que entre sola.** El sistema lee el fundido al recibir una cola. Darle otra en mitad de una canción la cortaría, así que cambiar el ajuste no le pide nada en ese momento.

| Lo que pasa después de cambiarlo con música sonando | ¿Se aplica? |
| --- | --- |
| Elegir una canción, «siguiente» o una fila de la cola, en Presto | Sí. Esa orden lleva cola nueva en vez de saltar dentro de la que hay |
| «Anterior», si pasa a la canción de antes | Sí, por lo mismo |
| «Anterior», si vuelve al principio de la que suena (lleva más de 3 segundos, o no hay otra antes) | No. Es la misma canción en la misma cola |
| Pausar y reanudar, o arrastrar la barra | No, por lo mismo |
| Volver a pulsar la canción que suena | Sí, por lo mismo |
| La lista avanza sola | No. Sigue como estaba |
| Teclas multimedia o Centro de Control | No. El sistema se mueve por la cola que ya tiene |

El precio es que esa orden, solo la primera tras el cambio, no aprovecha la canción ya cargada. Cuánto se nota no está medido. Volver a dejar el valor que había no cuenta como cambio.

Con el fundido encendido se repite la petición antes de cada cola, porque el servicio de audio puede haberse reiniciado. Apagado desde siempre, no se llama nunca. Al apagarlo se llama una vez, para quitarlo.

La canción que se prepara al pasar el ratón se mete detrás de la que suena y se retira antes del final. Con fundido, la siguiente entra unos segundos antes, así que ese margen crece lo que dure el fundido.

Por lo mismo, al arrastrar la barra dentro del solape el motor no comprueba que la canción suene: puede que el sistema ya haya pasado a la siguiente. Es el [margen del final de canción](fase-9-motor.md#cómo-está-hecho) más lo que dure el fundido.

## 4. Cómo está hecho

| Archivo | Qué hay |
| --- | --- |
| `Engine/CrossfadeControl.swift` | La función interna y si existe |
| `Engine/PlayerEngine.swift` | `crossfade`, y la petición justo antes de cada `setQueue` |
| `PrestoUI/Settings/CrossfadeSetting.swift` | La preferencia |
| `PrestoUI/Settings/SettingsView.swift` | La sección, y la altura con la que se abre la ventana |
| `PrestoUI/Settings/SettingsScene.swift` | Pide esa altura según la pantalla |
| `AppCore/Settings/CrossfadeLink.swift` | Une la preferencia con el motor, que no existe hasta la primera reproducción |

Componentes del sistema: `Toggle`, `Slider` con `step`, `LabeledContent` y `Section`. Ninguno propio.

## 5. Accesibilidad

- El interruptor y el deslizador tienen nombre. El deslizador dice «6 segundos», no la cifra suelta, y sube y baja de segundo en segundo.
- El valor escrito al lado se oculta a VoiceOver, porque ya lo dice el deslizador.
- Los textos siguen el tamaño de Presto. Visto al 200 %: nada se corta.
- El cambio de cifra no se anima con «Reducir movimiento».

## 6. Pruebas

| Prueba | Qué mira |
| --- | --- |
| `CrossfadeTests` | Orden (fundido y después cola), límites, función ausente o con otros parámetros, apagado, cambios con música sonando, cierre del servicio, arrastrar la barra dentro del solape |
| `CrossfadeSettingTests` | Lo guardado, lo que avisa, textos en los dos idiomas y la pantalla montada, leída como VoiceOver. La altura de la ventana según la pantalla |
| `CrossfadeLinkTests` | De la preferencia al reproductor de mentira, con el `AppEnvironment` de la app: falla si deja de unir el ajuste con el motor |
| Autotest `settings` | La sección en la ventana de verdad de `UIPreview`: 46 comprobaciones, todas bien. La primera vez se abre como en una pantalla con 600 puntos libres |

Se ha comprobado que fallan al pedir el fundido después de la cola, al no tener en cuenta el cambio pendiente y al quitar el margen de la canción preparada.

Captura de la pantalla sin la función: `PRESTO_CROSSFADE_MISSING=1 PRESTO_SETTINGS=1 PRESTO_SNAPSHOT=/ruta.png`.

## 7. Lo que se midió en el experimento

30-12-2026, macOS 27.3, app real, Mac en silencio.

| Pasada | Inicio de la segunda respecto al final de la primera |
| --- | --- |
| Sin fundido | +0,00 s |
| 6 s, 12 s y 12→3 s en `applicationQueuePlayer` | +0,00 s en las tres |
| 6 s en el objeto de MusicKit, volumen propio al 30 % | **−6,00 s**, con un solape de 6,05 s |

- La canción actual cambia a mitad del solape: la barra salta de 3 s antes del final de la primera al segundo 3 de la segunda.
- El volumen propio se respeta en las dos canciones que se solapan.
- Memoria del servicio: 89–90 MB antes y durante el solape, 62–81 MB después.
- Dos pasadas no sonaron: Apple respondió con el error 3062, demasiados dispositivos reproduciendo a la vez.

## 8. Lo que falta por oír

**31-12-2026:** los puntos 1, 3, 6, 7, 8 y 10 se han visto en la app real, sin sonido: posiciones y estados, en [fase-9-prueba-real.md](fase-9-prueba-real.md). Oírlo sigue pendiente.

Con la app real y sonido. Encender el fundido en Ajustes, poner una lista y arrastrar la barra a unos 20 segundos del final:

1. **Lo primero: una lista de cuatro canciones o más, dejándola avanzar sola.** Tras cada cambio de canción, mientras quede alguna por cargar, Presto añade la siguiente a la cola del sistema, alrededor de una décima de segundo después (medido con el reproductor de mentira). Como la canción actual cambia a mitad del solape, eso cae dentro: a 6 segundos, con unos 3 por delante. Hay que oír que no corta ni salta. El experimento no dice nada de esto, y el reproductor de mentira no puede saberlo.
2. Que suena bien a 6 segundos, y también a 1 y a 12.
3. Encenderlo con música sonando: no se corta. Al pulsar «siguiente», la que entra ya funde con la que va detrás.
4. Si «siguiente» a mano también funde o corta en seco. No se sabe.
5. Dos canciones seguidas de un mismo disco sin silencio entre ellas.
6. Repetir una canción, y la última de la lista.
7. Arrastrar la barra a los últimos segundos, dentro del solape. Con el reproductor de mentira pasa a la siguiente tarde lo que tarde el sistema en cambiar; cuánto tarda el de verdad no se sabe.
8. Editar la cola a mano durante el solape, por ejemplo quitar la canción que está entrando.
9. La letra durante el solape: cambia a mitad, con la canción.
10. Apagarlo y elegir otra canción: vuelve a pasar sin fundido.

VoiceOver tampoco se ha oído; se ha leído lo que recibe.

## 9. Cómo deshacerlo

Apagado, que es como viene, no se llama a la función. Para quitarlo del todo, revertir los commits de esta rama. Para quitar solo la pantalla, no pasar `crossfade` a `SettingsModel` en `AppEnvironment`.
