# Fase 2: reproductor

Rama: `fase-2-reproductor`. Empezada el 30-12-2026.

## Objetivo

Que suene: reproducir desde cualquier lista, cola con «a continuación» e historial, aleatorio y repetir, volumen propio, barra del reproductor funcional y teclado. Y que el clic se note inmediato.

## Decisiones y por qué

### El motor está detrás de un protocolo

`Engine/PlayerBackend.swift` define lo que se le pide al sistema (cargar una cola, reproducir, pausar, saltar, leer la posición). La implementación real usa `ApplicationMusicPlayer` de MusicKit; las pruebas usan un reproductor de mentira.

- **Por qué:** casi toda la lógica (cola, aleatorio, repetir, preparación, errores) se prueba sin audio, sin cuenta y sin tocar el historial de escucha: 75 pruebas en 5 segundos.
- **Cómo deshacerlo:** otro motor (por ejemplo MusicKit JS en una vista web, la alternativa descrita en `docs/MOTOR.md`) solo tiene que implementar ese protocolo.

### La cola es nuestra; el sistema solo ve una ventana

`PlaybackQueue` (lógica pura) guarda la lista completa, el orden aleatorio, el modo de repetición y el historial. Al sistema solo se le pasa una ventana de cuatro entradas: anterior, actual y dos siguientes (`QueueWindow`).

- **Por qué:** con miles de canciones, pasar la cola entera al sistema es lento, y su aleatorio solo baraja lo que tiene en su cola. Con la ventana, «reproducir 3.000 canciones en aleatorio» cuesta lo mismo que reproducir cuatro.
- **Consecuencia:** el aleatorio y «repetir todo» son lógica nuestra. «Repetir una» sí usa el modo del sistema, que funciona bien.
- **Cómo deshacerlo:** el tamaño de la ventana es una constante de `QueueWindow`.

### Preparar la canción con el ratón encima

`PlayerEngine.prepare(_:)` carga una canción en el reproductor del sistema sin que suene. Se llama cuando el ratón lleva 120 ms sobre una fila; caduca a los 12 segundos.

- **Por qué (medido):** un clic sin preparar tarda 0,6–0,7 s en sonar; con la canción preparada, 0,1 s. Es la diferencia entre «rápido» e «instantáneo».
- **Límites medidos:** hace falta que el ratón lleve encima unos 0,8 s; con 0,3 s no gana nada. Interrumpir una preparación con otra alarga la última a 2,3 s, así que se hacen de una en una y solo se prepara la última pedida. No se prepara si a la canción que suena le quedan menos de 17 s (estropearía el paso a la siguiente) ni durante una emisora.
- **Cómo deshacerlo:** no llamar a `prepare`. Todo lo demás funciona igual, solo que más lento.

### `playbackTime` miente: detector propio de «ya suena»

Si la pista no está cargada, el reloj del reproductor avanza y luego rebobina: dijo 39 ms cuando el audio salió de verdad a los 553 ms. `StartDetector` espera a que el reloj se asiente antes de dar la canción por empezada.

- **Por qué importa:** las cifras de la fase 0 se midieron con ese reloj y podían ser optimistas. Las de esta fase usan el registro del propio servicio de audio del sistema (`firstFrameWillRender`).

### Volumen propio, sin tocar el del sistema

`RelativeVolumeControl` usa una función del reproductor que no está en las cabeceras públicas (`setRelativeVolume:`).

- **Por qué:** `ApplicationMusicPlayer` no tiene volumen en macOS y cambiar el volumen del sistema para una sola app no es aceptable.
- **Riesgo:** Apple puede quitarla. Si desaparece, `isVolumeControlAvailable` es `false`, el control se oculta y todo lo demás sigue funcionando al volumen del sistema.
- **Comprobado en el registro del sistema:** el volumen se conserva entre canciones, entre colas nuevas y en las emisoras, y el volumen del sistema no cambia.

### Las órdenes no esperan ni lanzan errores

`play`, `pause`, `skipToNext`… vuelven en menos de 1 ms; la interfaz observa `status` (`loading` desde el mismo instante del clic) y `lastError`.

- **Por qué:** la respuesta visual tiene que estar en el mismo fotograma que el clic, aunque el audio tarde.

## Trampas encontradas

Cosas que no están documentadas por Apple y que costaron experimentos:

- **Insertar una entrada en la posición 0 de la cola tumba el servicio de audio del sistema** (`RemotePlayerService`, error `contentItemID.length > 0`). El motor no inserta nunca ahí.
- **Tras caerse, el servicio renace con el volumen a 1,0.** El motor reaplica el volumen con cada cola nueva.
- **Saltar antes de que el servicio asimile un cambio de la cola la rompe.** El motor espera a que lo confirme: las entradas que pone Presto vuelven con otro identificador. Como mucho, 1,5 s: con 350 ms se ponía una cola nueva cuando el servicio tardaba 400. Si se pone dos veces la misma cola, el servicio se queda con la primera y sus identificadores no cambian (`QueueConfirmation`).
- **El servicio atiende las colas de una en una.** La que llega con otra cargando no la sustituye: espera a que acabe (visto: 29 de 29), y varios clics son varias cargas seguidas. El motor la guarda hasta entonces y manda solo la última. Lo mismo al pasar el ratón por varias filas sin nada sonando.
- **Tras «entrada inesperada», `play()` vuelve a mandar la cola entera** y corta la música, aunque la canción ya suene. Con una cola así se manda la orden de sonar suelta (`playLoaded`).
- **Cambiar la cola apoyándose en una entrada que el servicio ya no tiene también lo tumba** (`MPSectionedIdentifierList addDataSource:…afterItem:`). Justo después de una cola nueva, MusicKit sigue enseñando las entradas de la anterior (visto: 380 ms después). El motor solo la retoca con todo confirmado y sin nada a medio contestar, y una cola nueva espera al cambio que vaya de camino.
- **`affectsListeningHistory = false` no es un «modo privado».** Se probó creyendo que evitaba ensuciar el historial; lo que hizo fue quitar del historial reciente las canciones reproducidas así. No se usa.
- **El sistema solo precarga la entrada inmediatamente siguiente.** Por eso la canción preparada se coloca pegada a la actual, sin aparecer en nuestra cola.
- **El sistema quita de su cola las pistas que Apple no reconoce.** El motor las quita también de la nuestra y avisa con `notPlayable`.
- **Los vídeos musicales no se pueden reproducir** con este motor en macOS (`MusicVideo` no es reproducible por `ApplicationMusicPlayer`).

## Mediciones

Medido con `EngineProbe` contra Apple Music real, en Debug, con el Mac silenciado. «Audio» es el instante en que el servicio del sistema entrega el primer fotograma de sonido.

| Caso | Fase 0 (reloj optimista) | Audio real |
| --- | --- | --- |
| Primera canción tras abrir la app | 1,4–2,1 s | 1,03–1,36 s |
| Clic en una canción sin preparar | 0,77–1,0 s | 587–704 ms |
| Clic con el ratón encima 0,8 s o más | | 114–138 ms |
| Clic con el ratón encima 0,5 s | | 293–495 ms |
| Clic en una canción preparada, estando parado | 49–86 ms | 66–68 ms |
| Siguiente de la cola | 180–250 ms | 98–152 ms |
| Anterior | | 463–542 ms |
| Reanudar tras pausa | 44–61 ms | 22–60 ms |
| Salto dentro de la canción | 260 ms | 42–51 ms |
| Emisora en directo, en frío | 2,0 s | 1,17 s |

Objetivo del plan: reproducir una canción preparada en menos de 250 ms. Se cumple.

Memoria: el proceso de prueba ocupa 11–13 MB y el servicio de audio del sistema 64–90 MB. Ese servicio no lo controlamos; por eso la app tiene que quedarse en unos 60 MB.

Hilo principal: cargar una cola nueva lo ocupa unos 47 ms dentro de MusicKit. Leer y cambiar la posición (30–70 ms) ya va en segundo plano.

### Dentro de la app real

`Scripts/playback-check.sh` abre la app en Release, reproduce unos cuatro segundos la canción más reciente del historial (así no cambia nada en él), pausa, reanuda y salta a la mitad. Por defecto solo se ejecuta con el Mac silenciado.

| Medida (30-12-2026, pantalla bloqueada) | Resultado |
| --- | --- |
| Clic → la barra enseña la canción | 4 ms (antes de la corrección de abajo, 168 ms) |
| Clic → suena, primera canción tras abrir la app | 1,4–1,5 s |
| Pausa reflejada en la barra | 42–56 ms |
| Reanudar | 28–42 ms |
| Barra medio segundo después de saltar a la mitad | 50,2 % |
| Memoria antes de reproducir | app 78 MB |
| Memoria sonando | app 81 MB + audio 67–69 MB = 148–150 MB |
| Memoria sonando, tras la dieta de memoria de la fase 1 | app 41 MB + audio 69 MB = **110 MB** |

Dos correcciones que salieron de medir:

- **La barra no espera al motor.** La primera orden ocupa el hilo principal mientras arranca el reproductor del sistema, y la barra tardaba 168 ms en enterarse. Ahora `PlayerCoordinator` pinta la canción pulsada antes de dar la orden.
- **Al pausar no se pregunta la posición al sistema.** Esa lectura ocupaba el hilo principal 35–49 ms. La barra ya sabe por dónde iba.

Lo que queda mal: la primera canción tras abrir la app tarda 1,4 s porque hay que arrancar el servicio de audio del sistema. Se podría arrancar por adelantado, a cambio de memoria; queda para la fase de rendimiento. La memoria total, que estaba justo en el tope de 150 MB, queda en 110 MB con la dieta de memoria de la app (ver el diario de la fase 1).

### Cómo se une con la interfaz

- `PlayableMapper` convierte una fila de la interfaz en una pista reproducible sin guardar nada más: en las respuestas reales revisadas, el identificador de reproducción coincide con el de la canción. La cola es la página entera, empezando por la fila pulsada.
- `PlayerCoordinator` crea el motor con la primera reproducción (no al arrancar: mirar la biblioteca no debe pagar el arranque del audio).
- **Una sola regla:** se le da la orden al motor y, en la misma llamada, se copia a la interfaz lo que el motor ya sabe. La cola y el estado del motor cambian en el acto; lo que tarda es el sistema en sonar. Así no hay dos versiones de la cola que puedan discrepar, y si la interfaz se adelanta con algo que el motor no acepta, se corrige sola.
- **La posición no se escribe de forma periódica.** Solo al empezar a sonar, pausar, saltar y cambiar de canción; entre medias la interfaz la calcula con el reloj.
- **Cómo deshacerlo:** si alguna canción necesita datos de reproducción que la fila no lleva, el sitio es `PlayableMapper.track`.

## Interfaz completa del reproductor

Hecha en la rama `trabajo/fase-2-interfaz` (7 commits) y fusionada aquí.

- **Barra:** transporte, aleatorio, repetir, progreso arrastrable (un solo salto al soltar), volumen desplegable, estado de carga y emisoras en directo.
- **Panel de cola:** «a continuación» e historial en la misma lista, reordenable arrastrando, con quitar y vaciar.
- **Páginas:** la fila que suena se marca sin repintar la página; botones de reproducir en filas, tarjetas y cabeceras; menú contextual con «Reproducir a continuación» y «Añadir al final».
- **Menú Controles** con sus atajos.
- **Volumen recordado** entre arranques.
- **Tarjetas:** un álbum o una playlist ya guardados suenan en la misma llamada; si no, la barra enseña la tarjeta cargando mientras se piden sus canciones.

### Mediciones de la interfaz (UIPreview, Release, pantalla bloqueada)

| Qué | Resultado |
| --- | --- |
| Repintar la barra al cambiar de canción | mediana 10,9 ms, máximo 14,2 |
| Abrir la cola con 2.000 entradas | primera vez 32,2 ms; después 1,9–19,5 ms |
| Scroll de la cola entera | mediana 6,9 ms, p95 8,8 |
| Procesador sonando a la vista / oculta / en pausa | 2,0 / 0,2 / 0,0 ms por segundo |
| Evaluaciones de la página al cambiar de canción | 0 (solo 3 de la celda del icono) |
| Scroll de la lista de 3.000, antes y después | 3,6 ms → 3,9–4,1 ms |
| Memoria de UIPreview en reposo, antes y después | 79 MB → 83 MB |

- La primera apertura de la cola (32 ms) no cumple «mismo fotograma». El panel se conserva 60 s tras cerrarlo para que las siguientes sí.
- Las listas son algo más lentas (0,3–0,5 ms de mediana) por la marca de «sonando».

### Mediciones en la app real, con todo unido (30-12-2026, pantalla bloqueada)

| Medida | Resultado |
| --- | --- |
| Clic → la barra cambia en el modelo | 10–11 ms (incluye crear el motor, 8–9 ms) |
| Clic → la barra está pintada | 63 ms (187 ms antes de ceder el hilo, ver abajo) |
| Clic → suena, primera canción | 1,36–1,48 s |
| Lo que ocupa la orden de pausar | 4–5 ms |
| Reanudar → vuelve a sonar | 54–59 ms |
| Memoria sonando | app 42 MB + audio 67–68 MB = **110 MB** |
| Navegación sin reproducir (`measure.sh`) | primera visita 117 ms, ya visitada 77 ms, 46 MB |

**Ceder el hilo antes de hablar con el sistema (commit `cb2fcb1`).** La primera orden al reproductor del sistema ocupa el hilo principal más de 150 ms, y la barra no se pintaba hasta que acababa: 187 ms tras el clic. El motor espera ahora 1 ms antes de esa llamada y la interfaz pinta primero: 63 ms. El sonido no se retrasa de forma medible. Para deshacerlo: `PlayerEngine.paintGap`.

### App Nap falsea las mediciones con la pantalla bloqueada

Tras unos 45 s con la ventana sin verse, macOS frena el proceso: el mismo scroll pasa de 6 a 45 ms. Las pruebas automáticas declaran ahora actividad mientras duran. No se ha comprobado si App Nap afecta a la app real con música sonando y la ventana tapada.

### Diferencias con el cliente oficial

- El panel de cola se superpone a la página en vez de estrecharla (así no la repinta), y no tiene animación de apertura.
- Cada entrada muestra la duración y una ✕ al pasar el ratón, en vez de «…». Faltan los botones ∞ y de transición.
- Los tiempos solo se ven con el ratón sobre la línea de progreso o al arrastrar.
- Una canción repetida en una playlist se marca en todas sus filas.

## Pruebas

381 en la rama. Las de esta fase:

- 75 del motor con el reproductor de mentira: pista reproducible, cola (aleatorio, repetir, historial, mover, quitar), ventana, detector de inicio y motor completo (órdenes, preparación, errores, edición de la cola mientras suena).
- 43 de la interfaz del reproductor (`PlayerTests`): cola, reloj, fila marcada.
- 16 del paso de filas a pistas y de la cola del motor al panel (`PlayableMapperTests`).
- 31 del coordinador con el motor de verdad y el reproductor de mentira (`PlayerCoordinatorTests`): cada orden de la barra y de la cola, volumen recordado, fin de canción y de lista, pausa desde fuera, errores, tarjetas y emisoras.
- 7 de las órdenes de reproducir desde las páginas con un servidor de mentira (`LivePagePlaybackTests`).
- `PRESTO_SELFTEST=1 swift run -c release UIPreview`: la interfaz con clics simulados.
- `Scripts/playback-check.sh`: la app real reproduciendo, con sus tiempos.
- `EngineProbe`: escenarios contra Apple Music real.

El reproductor de mentira vive en `Tests/EngineTestSupport` para que lo compartan las pruebas del motor y las de la app.

## Incidencias durante las pruebas reales

- **Historial de escucha:** todo lo que suena entra en el historial de la cuenta, aunque sean unos segundos. Las pruebas usan canciones que ya están en él. `affectsListeningHistory` no sirve para evitarlo: saca canciones del historial reciente y, al volver a reproducirlas, no recuperan su sitio.
- **Servicio de audio:** se cae al insertar en la posición 0. Al renacer suena un instante a volumen 1,0 de la app.

## Sin comprobar

- **Con la pantalla bloqueada no se ha podido ver:** el cristal y los colores sobre él, la animación de las barritas, el spinner de carga, y en modo oscuro el texto de la barra lateral (en las capturas sale apagado; puede ser un artefacto de la captura).
- **Ningún atajo de teclado se ha pulsado de verdad,** ni ningún botón con el ratón real: todo con clics simulados.
- **En la app real solo se ha probado una canción suelta** (reproducir, pausar, reanudar, saltar). La cola, siguiente y anterior, las tarjetas, las emisoras y el volumen están probados con el reproductor de mentira, no con Apple Music: probarlos de verdad cambia el historial de escucha.
- La vuelta natural de «repetir todo», las teclas multimedia, el Centro de Control y la recuperación tras una caída del servicio: solo con el reproductor de mentira.
- Cuenta sin suscripción y permiso denegado.
- Emisoras que no son en directo y canciones subidas por el usuario.
- AirPlay, red lenta y sesiones largas.
- Cómo se oye el volumen: solo hay registro, nadie lo ha escuchado.
- VoiceOver.

## Pendiente

- Preparar la canción con el ratón encima desde las listas: el motor lo sabe hacer, falta el aviso desde la interfaz.
- Enseñar los errores de reproducción: hoy la barra vuelve a pausa y el error solo queda en las medidas.
- Las acciones de letras, salida de audio y «más» de la barra están sin conectar.
- La primera canción tarda 1,4 s: arrancar el servicio de audio por adelantado (fase 6).
