# Fase 9: motor, cola y reproducción automática

Rama `trabajo/fase-9-motor`, desde `3db0822`. Arregla los fallos del motor, del coordinador del reproductor y del reparto con el vídeo que encontró la revisión, y añade la reproducción automática al acabarse la cola.

**Estado:** hecho y probado con un reproductor del sistema de mentira. No se ha reproducido música ni abierto la app real. Lo que eso deja sin comprobar está [al final](#sin-comprobar).

## Qué cambia para quien la usa

| Antes | Ahora |
| --- | --- |
| Arrastrar la barra hasta el final, o adelantar en los últimos segundos, daba error | Pasa a la siguiente canción, o acaba la lista |
| Con una tarjeta cargando, pausar no hacía nada y la tarjeta sonaba al llegar | La descarta. Si había música, queda en pausa |
| Con «repetir una», o al saltar desde el Centro de Control, la barra y la letra seguían por donde iban | Se corrigen: en el acto si el sistema avisa y, si no, en 5 segundos como mucho |
| Tras dormir el Mac, una pausa de fuera enseñaba el final de la canción | Enseña la posición de verdad |
| Una pausa o un «siguiente» de fuera mientras cargaba una canción acababa en error, o la música volvía | Vale lo que se ha pedido |
| La tecla de reproducir, con la lista acabada o tras un error, hacía sonar algo que la barra no enseñaba | Vale lo mismo que el botón de la barra |
| Con la lista acabada, «siguiente», borrar y reordenar no hacían nada, y barajar no barajaba | Hacen lo que se ve |
| Con «repetir todo», «anterior» en la primera canción la volvía a empezar | Va a la última |
| Doble clic en una canción repetida de una playlist empezaba en la primera de ellas | Empieza donde se ha pulsado |
| «A continuación» sobre un disco sin cargar llegaba desordenado, se perdía si había una tarjeta cargando o arrancaba encima de un vídeo | Guarda su turno, espera a la tarjeta y no arranca si ya se ha elegido otra cosa |
| Con la cola vacía, añadir algo mientras cargaba una tarjeta la cancelaba | Va detrás de sus canciones. Si la tarjeta no trae nada, suena lo añadido |
| Con una emisora, lo añadido a la cola no sonaba nunca | Suena en su lugar |
| Tras un fallo a mitad de canción, reanudar y pausar mientras cargaba la devolvía a 0:00 | Sigue por donde iba |
| Un vídeo pausado con la tecla arrancaba al poner música y la callaba. Pausado con el botón, la tecla no lo reanudaba | Las dos cosas van bien |
| Al tocar la cola tras un error, el aviso salía otra vez | De cada fallo se avisa una vez |

## Cómo está hecho

**El reloj es de quien crea el motor** (`EngineClock`). En la app es el del sistema; en las pruebas, `ManualClock`, que solo avanza cuando se le dice. Las del motor y las del coordinador ya no esperan de verdad. Cuidado al escribir pruebas: esperar directamente a algo que duerme en ese reloj (`await backend.play()`) no acaba nunca; para lo que llega de fuera está `backend.externalPlay()`.

**Lo que no da tiempo a comprobar se da por bueno.** Para saber que una canción suena hacen falta 0,8 segundos. Si queda menos de 1,5, el motor no lo comprueba: lo que venga después es un final de pista como cualquier otro. Con [fundido](fase-8-fundido.md) la siguiente entra antes, y a ese margen se le suma lo que dure.

**`heldPosition`** recuerda por dónde seguir cuando no vale lo que tenga el sistema: la orden ha fallado, se ha caído el servicio o se ha pausado antes de mandársela. También si se pausa una cola nueva que tenía que empezar a mitad y aún está cargando. Lo siguiente que suene va con cola nueva desde ahí. Con la cola recién puesta no hay dónde mover la posición, así que primero se prepara, luego se mueve y luego suena; si aun así empieza por el principio, se mueve entonces.

**El motor avisa cuando lee la posición** (`readingCount`). El coordinador la compara con la que se enseña y solo escribe si se separan más de 0,1 segundos: con la buena no se repinta nada. Como un salto de fuera no siempre avisa, mientras suena algo **y se ve la app** se vuelve a leer cada 5 segundos y justo después de donde debería acabar la canción. Tapada, en pausa o con una emisora, no queda nada en marcha.

**La cola no se vuelve a traducir si no ha cambiado.** Pausar, reanudar o saltar dentro de la canción ya no recorre las 3.000 entradas de Canciones.

**Lo que se añade a la cola pasa por una lista de espera** en `PlayerCoordinator`. Cada petición guarda cuántas elecciones se habían hecho (`choices`). Al llegar con la cola vacía, suena solo si ese número es el mismo; si no, queda lista, en pausa. Con una tarjeta cargando se espera siempre. Que la tarjeta no traiga nada no cuenta como una elección (`cardFailed`). Al cambiar de cuenta se cancela todo.

**Nada se queda detrás de una emisora**, que no se acaba. Lo que llega tarde ocupa su sitio, sonando o en pausa según esté ella. Si la emisora se eligió después de pedirlo (`stationChoice`), se descarta: al ponerla se cambia toda la cola, y también se habría ido si hubiera llegado a tiempo.

**Las filas repetidas llevan un número** (`TrackRow.occurrence`), que ponen las playlists. Si la lista cambia entretanto y esa repetición ya no está, se empieza por la primera.

**El vídeo no se alterna: se pausa** (`VideoPlayerModel.pause()`). Y un «suena» que llega después de confirmada la pausa es que alguien lo ha reanudado; antes, es un aviso atrasado. Cada vez que se carga un vídeo se olvida la pausa anterior, también al recargar el mismo tras un fallo: si no, uno en pausa arrancaría solo y callaría la música.

## Reproducción automática

Un botón con el infinito en la cabecera de la cola, como en Música. **Apagada de fábrica**; se recuerda entre arranques (`player.autoplay`).

- Al empezar la última canción se pide su emisora: `GET /v1/catalog/{tienda}/songs/{id}/station`. Una petición por cola, no por canción. Las de la biblioteca se piden por su número de catálogo; las subidas por el usuario no tienen, y con ellas la cola se acaba como siempre.
- Al acabar, la emisora entra sin esperar a la red. Si aún no ha llegado, entra al llegar, salvo que ya se haya elegido otra cosa o se haya añadido algo a la cola: entonces lo siguiente es eso. Si falló, se intenta una vez más.
- «Siguiente» en la última canción pasa a la emisora. Si no ha llegado, la canción sigue y se pasa al llegar, salvo que entretanto se pause, se mueva la posición, se añada algo o se ponga «repetir».
- No se pide con «repetir», con algo detrás ni con una emisora sonando.
- Que no haya emisora no es un error y no avisa. Si la emisora llega pero el sistema se niega a reproducirla, se avisa como con cualquier otra.
- «Anterior» vuelve a la última canción de la lista. Al dejar una emisora, no se queda en la cola: en el sistema no se puede mezclar con canciones.

| Pieza | Dónde |
| --- | --- |
| Con qué se sigue y cuándo se pide | `AppCore/Player/Autoplay.swift` |
| El enganche con el final de la cola | `PlayerEngine.onQueueEnd` y `continueAfterEnd(with:)` |
| El botón | `QueueHeader`, en `PrestoUI/Queue/QueuePanel.swift` |

## AppKit

`AppCore/Player/AppPresence.swift` importa AppKit. No dibuja nada: dice si la app se ve, para no leer la posición con las ventanas tapadas, y avisa al volver a ella y al despertar el Mac.

| Qué usa | Por qué no SwiftUI |
| --- | --- |
| `NSApp.occlusionState` y `didChangeOcclusionStateNotification` | `scenePhase` no avisa cuando otra ventana tapa la de Presto: sigue en `.active` (comprobado en la [auditoría de la fase 8](fase-8-auditoria.md), apartado 8). `WindowVisibilityReader` da lo mismo, pero de una ventana, y aquí cuentan todas: también el minirreproductor |
| `NSApplication.didBecomeActiveNotification` | El coordinador no es una vista y no tiene `scenePhase` |
| `NSWorkspace.didWakeNotification` | SwiftUI no dice cuándo despierta el Mac, y dormido el reloj de la barra sigue contando |

## Decisiones que conviene validar

1. Con una emisora sonando, «añadir a la cola» pone la canción en su lugar. La otra opción era esperar a un final que no llega.
2. La tecla de reproducir con la lista acabada la empieza de nuevo. La otra opción, vaciar la cola del sistema al acabar, no se puede comprobar sin reproducir.
3. Al volver a empezar una lista barajada se conserva el orden que se ve. Música podría barajarla otra vez; no se ha comprobado.
4. La posición se relee cada 5 segundos mientras se ve la app. La lectura iba fuera del hilo principal; ya no, porque cerraba la app: ver [fase-9-prueba-real.md](fase-9-prueba-real.md#la-app-se-cerró-sola-al-leer-la-posición).
5. Lo que se pidió añadir y llega tarde no se pierde aunque entretanto se haya puesto otra cosa: va a la cola nueva. La excepción es una emisora elegida después: no tiene cola, y se descarta.
6. Añadir algo con la cola vacía y una tarjeta cargando ya no lo pone a sonar en el acto: espera a la tarjeta, que es lo primero que se pidió.

## Pruebas

Cada arreglo tiene una prueba. Para comprobarlo se han deshecho, uno a uno, 33 trozos del código nuevo, y en todos falla al menos una. Con dos no fallaba ninguna la primera vez: una prueba se ha hecho más estricta y se ha añadido otra. Una revisión independiente encontró una tercera, en la pausa del vídeo, que ya tiene la suya; en lo corregido después se han deshecho otros 16 trozos, y en todos falla alguna.

Las de tarjetas y vídeo (`LivePagePlaybackTests`, `VideoCoordinatorTests`) usan también `ManualClock`. Lo que llega de otros hilos se espera con `clock.wait(until:)`: el plazo es de verdad, 60 segundos, y solo evita quedarse colgado.

El autotest de `UIPreview` pulsa el infinito y comprueba que se enciende y se apaga (`PRESTO_SELFTEST_ONLY=player`).

Lo que esta rama conecta en `AppEnvironment` es una línea que ninguna prueba mira (las que lo crean entero son de las carátulas y del fundido), y lo que llama (`Autoplay.source`) sí está probado contra un servidor de mentira.

## Sin comprobar

**31-12-2026:** lo que se ha visto ya con el reproductor real está en [fase-9-prueba-real.md](fase-9-prueba-real.md). La reproducción automática sigue sin probarse.

Hace falta reproducir de verdad para saber:

- Que una cola nueva acepte moverse a mitad de la canción antes de sonar (preparar, mover, reproducir). Si no lo acepta, está el segundo intento.
- Si el sistema dice «pausado» un momento mientras carga. El motor espera 0,5 segundos antes de creérselo; si durara más, la barra enseñaría una pausa que se corrige sola.
- Qué avisa MusicKit al dar la vuelta con «repetir una» y al saltar desde el Centro de Control. Si no avisa, lo recoge la lectura de cada 5 segundos.
- Que la tecla multimedia llegue a la ventana de vídeo.
- La reproducción automática con una emisora real: cuánto tarda en entrar y si Apple da emisora para cualquier canción.

Cómo probarlo a mano: encender el infinito, poner la última canción de un disco, arrastrar la barra casi hasta el final y esperar.

## Al fusionar

Mirado con `git merge-tree`, sin fusionar nada. En los `Localizable.strings` chocan los bloques del final: valen los dos.

| Rama | Dónde | Qué dejar |
| --- | --- | --- |
| `trabajo/fase-8-fundido` | `PlayerEngine.swift`, dos sitios | Las propiedades de las dos. En `startFresh`, la llamada a `begin` de aquí (con `base` e `isFresh`) y, dentro, `self?.sendCrossfade()` antes de `setQueue` |
| `trabajo/fase-9-datos` | `LivePageSource.enqueue(_:next:)` | La condición de allí (`!state.isPartial`) y la llamada de aquí, con `await settled(route)` dentro |
| | `PlayerCoordinator.swift`, cuatro sitios | Las dos cosas en todos. Además, `whatFollows` tiene que devolver `nil` si `restTask` no lo es: la lista no se ha acabado, le falta llegar el resto |
| | `LivePagePlaybackTests` y `VideoCoordinatorTests`, la función `wait` | La de aquí, con `clock.wait(until:)`: el reproductor de mentira va con ese reloj y si nadie lo avanza no suena nada |
| | `README.md` de esta carpeta | Las dos filas |
| `trabajo/fase-8-atajos-menus` | Solo los textos | Las dos cosas |

## Cómo deshacer

Cada cosa va en su commit; `git log --oneline 3db0822..trabajo/fase-9-motor` los enseña. La reproducción automática se puede quitar sola: sin `player.connectAutoplay(…)` en `AppEnvironment` no hay botón ni peticiones.
