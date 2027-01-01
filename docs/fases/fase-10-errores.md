# Fase 10 — «No se ha podido reproducir», sin patrón claro

Rama `trabajo/fase-10-errores`. macOS 27.3. Sin abrir la app ni reproducir nada: la causa sale del registro que guarda macOS, y los arreglos se han probado con el reproductor de mentira.

## 1. Qué pasaba

**El sistema contesta con un error a una canción que sí está cargando, y Presto se lo creía.** MediaPlayer pone la cola en el servicio de audio y comprueba que la primera canción sea la pedida. A veces lo hace antes de que el servicio sepa cuál es, no le cuadra y se rinde: `MPMusicPlayerControllerErrorDomain` 6, «Prepare queue failed with unexpected start item». El servicio, por su cuenta, sigue cargándola.

Lo que dice el registro:

- **46 de los 49 errores al preparar guardados** (de 196 preparaciones) son ese. De los otros tres, uno es una interrupción, que no se enseña, y dos son el límite de dispositivos (abajo).
- Uno de los que salen en uso normal, paso a paso: a los 37 ms de pedirla, el error; 8 ms después Presto manda callar; medio segundo más tarde Apple autoriza la canción sin ninguna pega y queda cargada, en pausa. Al volver a pulsar, suena.
- **La misma cola pedida otra vez, en el mismo proceso, funcionó 9 veces de 10.** La vez más rápida, a los 0,42 s del error.
- En los cinco fallos de los que se conserva el detalle, entre 1 y 6 ms antes, el servicio se queja de una entrada sin ningún identificador. En ninguna de las preparaciones que salieron bien aparece en ese hueco. De los demás no se guarda ese mensaje, así que no se puede contrastar más.
- Parece aleatorio porque depende de lo que el servicio ya conozca. Falla más con números de catálogo altos, los de las canciones nuevas (29 de 67, contra 4 de 108), pero también con bajos: no es la causa.

**El mismo código 6 es también el límite de dispositivos.** Las dos veces que salió «Failed to prepare to play», el servidor había contestado 3062, «You have reached your device limit». **Ese 3062 se queda en el servicio: a la app le llega el código 6 sin nada dentro.** Lo mismo sale con una canción que no existe. Por eso el mensaje solo puede decir que quizá sea eso.

En uso normal no hay ningún 3062, ni siquiera con Música abierta a la vez: la licencia seguía activa.

## 2. Todos los caminos hasta el aviso

| Causa | ¿Falso? | Qué se hace ahora |
| --- | --- | --- |
| Código 6, «unexpected start item» | **Sí.** La canción está cargando | Se pide otra vez, una sola, a los 0,5 s, y mientras tanto sigue «cargando». Si vuelve a fallar, se dice |
| Lo mismo, pero la canción pedida ya suena | **Sí** | Se deja sonar |
| Al sonar, el sistema enseña una canción que no coincide ni en número ni en título | **Sí**, salvo que sea la de al lado: Apple cambia unas versiones por otras | Solo es un fallo si coincide con otra de la cola y falta la pedida |
| 12 s sin sonar, contando lo que tarda el sistema en aceptar la orden | **Sí** con la red lenta: fallaba justo al empezar | El plazo cuenta desde que la acepta, y no corre mientras el reloj avanza |
| El servicio de audio se cierra con la música en pausa | **Sí.** No se ha cortado nada | No se avisa. Al reanudar, sigue por donde iba |
| MusicKit no entiende los datos de la canción | No, pero decía «no disponible» | Se dice que no se ha podido y se apunta el error de verdad |
| Código 6, «Failed to prepare to play», o sin texto | No. Límite de dispositivos o canción que no existe | No se repite. El mensaje nombra las dos |
| 3059 o 3062, si algún día llega dentro del error | No | No se repite ni se prueba otra cosa. «Ya suena en otros dispositivos» |
| Sin conexión | No | Se mira al fallar. «No se ha podido conectar» |
| Código 1, o canción que Apple no ofrece | No | «Apple Music no ofrece esto» |
| 12 s de verdad sin sonar | No | No se repite: así puede verse también el límite de dispositivos. Se piden las dos comprobaciones |
| El servicio se cierra sonando o cargando | No | Igual que antes: cargando se rehace una vez; sonando se avisa. Ahora dice qué ha pasado |
| Suena la de al lado porque Apple ha quitado la pedida | No | Igual que antes |
| Una página, tarjeta o lista sin nada reproducible (`LivePageSource`) | No es del motor | Sin cambios: enseña el fallo de la página, y si no lo hay, el mensaje general |

Cada motivo, el servicio cerrado y la canción sin reconocer, tiene un solo intento por orden: como mucho son tres colas, y nunca un bucle. Pulsar otra cosa o pausar anula el que esté esperando.

## 3. El registro

Cada fallo, y cada vez que uno se arregla solo, deja una línea en el registro del sistema, también en la compilación de publicación:

```
/usr/bin/log show --last 1d --predicate 'subsystem == "app.presto.Presto" AND category == "Player"'
```

```
notPrepared [MPMusicPlayerControllerErrorDomain 6, entrada inesperada] · al pedirla · clic (repetida), 0.61 s · songs · no suena la 1 de 3, esperada la 1 de 3
```

Tipo de error, dominio y código, paso, orden y segundos, tipo de pista y cómo estaba el sistema. Sin títulos, números de canción ni datos de la cuenta; el texto que escribe Apple va tachado (`privacy: .private`). `player.recovered` en el panel, y nivel «notice» en el registro, son los que se han arreglado solos.

Los mismos están en **Visualización › Panel de rendimiento** (⇧⌘D), en «Fallos al reproducir»: los últimos 20, aparte de las medidas para que no los empujen fuera. Se pueden seleccionar y copiar.

## 4. Pruebas

Una por arreglo, con el reproductor de mentira y el reloj inyectado, en `PlayerEngineTests`, `PlayableTrackTests`, `PlayerCoordinatorTests`, `DisplayMapperTests` y `MetricsTests`. Se han quitado los arreglos, en dos rondas, y cada prueba ha fallado sin el suyo. Lo que hace `MusicKitBackend` (mirar la red, dejar pasar el error de los datos) no tiene prueba: crearlo arranca el reproductor del sistema.

## 5. Límites y lo que no se ha comprobado

- **El reintento no se ha visto con música de verdad.** Que pedirla otra vez funciona sale del registro, de cuando lo hizo una persona o una prueba; los 0,5 s, de que lo más rápido visto son 0,42.
- **El texto «unexpected start item» se lee del error que llega a la app.** Se ha visto en el registro del sistema, no dentro de la app. Los textos de los códigos 1 y 2 sí llegaban en las pruebas de la fase 0, y es el mismo camino. Si este no llegara, no se repetiría nada y en el registro saldría `notLoaded` en vez de `notPrepared`.
- Un 3062 puede quedar detrás de un «unexpected start item», que llega antes de que Apple conteste. En ese caso hay una repetición, una sola.
- Por probar con música: si crear la cola sin decir por cuál empieza, cuando es la primera, evita la comprobación que falla. Ahorraría el medio segundo.
- Las canciones de la biblioteca sin equivalente en el catálogo fallaron 13 veces de 13, siempre en la primera orden de una app recién abierta, y también cargaban bien. Nunca se repitieron en el mismo proceso: deberían ir con este arreglo, sin comprobar.
- El efecto de la carátula que sigue cargando mientras ya suena **no comparte causa**: aquí no llega a sonar nada. No se ha tocado.
- Ventana del panel con fallos y mensajes nuevos: sin mirar en pantalla.

## 6. Deshacerlo

El reintento es `PlayerEngine.prepareAgain`; sin él vuelve el aviso a la primera. El resto son condiciones sueltas en `confirm`, `sync` e `isNeighbor`.
