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
- **Saltar menos de 300 ms después de editar la cola la rompe.** El motor espera 350 ms.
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

- `PlayableMapper` convierte una fila de la interfaz en una pista reproducible sin guardar nada más: en las 399 canciones de las respuestas reales revisadas, el identificador de reproducción coincide con el de la canción. La cola es la página entera, empezando por la fila pulsada.
- `PlayerCoordinator` crea el motor con la primera reproducción (no al arrancar: mirar la biblioteca no debe pagar el arranque del audio) y observa su estado para repintar la barra.
- **Cómo deshacerlo:** si alguna canción necesita datos de reproducción que la fila no lleva, el sitio es `PlayableMapper.track`.

## Pruebas

- 75 pruebas del motor con el reproductor de mentira: pista reproducible, cola (aleatorio, repetir, historial, mover, quitar), ventana, detector de inicio y motor completo (órdenes, preparación, errores, edición de la cola mientras suena).
- 10 pruebas del paso de filas a pistas y de la cola de una página (`PlayableMapperTests`).
- `Scripts/playback-check.sh`: la app real reproduciendo, con sus tiempos.
- `EngineProbe`: escenarios contra Apple Music real (`formatos`, `principal`, `anticipo`, `cola`, `volumen`, `biblioteca`, `emisora`), que dejan un registro con los tiempos.

## Incidencias durante las pruebas reales

- **Historial de escucha:** las pruebas reprodujeron 89 arranques de 1–5 s, siempre de canciones que ya estaban en el historial reciente. El experimento con `affectsListeningHistory` sacó cuatro canciones de las 50 últimas; se volvieron a reproducir y han vuelto, pero en los primeros puestos: **el orden original del historial reciente no se recupera**. La prueba de radio añadió una canción nueva al historial (la que sonaba en Apple Music 1).
- **Servicio de audio:** se cayó dos veces por la inserción en la posición 0 (hay dos informes en los diagnósticos del sistema). Al renacer sonó un instante a volumen 1,0 de la app, con el Mac silenciado.

## Sin comprobar

- La vuelta natural de «repetir todo», las teclas multimedia, el Centro de Control y la recuperación tras una caída del servicio: solo con el reproductor de mentira.
- Cuenta sin suscripción y permiso denegado.
- Emisoras que no son en directo y canciones subidas por el usuario.
- AirPlay, red lenta y sesiones largas.
- Cómo se oye el volumen: solo hay registro, nadie lo ha escuchado.
- Mediciones en Release.

## Pendiente

- Interfaz completa del reproductor (cola, volumen, teclado, fila que suena marcada): en curso.
- Preparar la canción con el ratón encima desde las listas: el motor lo sabe hacer, falta el aviso desde la interfaz.
- Recordar el volumen entre arranques.
- Pruebas del coordinador con un motor de mentira.
