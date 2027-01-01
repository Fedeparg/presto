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
| Código 6, «unexpected start item» | **Sí.** La canción está cargando | Con la orden de sonar ya dada, el servicio la cumple al cargar (visto 10 veces, entre 0,45 y 0,68 s después del error): si en 1,5 s no corre el reloj de la canción nueva, se pide otra vez, una sola. Sin esa orden, a los 0,5 s. Lo que se prepara con el ratón también sirve aunque salga este error. Mientras tanto sigue «cargando», aunque el sistema diga «suena» por la de antes. Si vuelve a fallar, se dice |
| Lo mismo, pero la canción pedida ya suena, o empieza en ese medio segundo | **Sí** | Se deja sonar. Si la paran desde fuera en ese rato, parada se queda |
| Al sonar, el sistema enseña una canción que no coincide ni en número ni en título | **Sí**, salvo que sea la de al lado: Apple cambia unas versiones por otras | Vale si el sistema tiene toda la ventana y va por su sitio. Si falta alguna, puede ser la pedida: es un fallo |
| 12 s sin sonar, contando lo que tarda el sistema en aceptar la orden | **Sí** con la red lenta: fallaba justo al empezar | El plazo cuenta desde que la acepta y desde la última vez que el reloj avanzó, con un tope de 15 s: la que empieza justo al final tiene tiempo de confirmarse, y la que no acaba de arrancar no se queda «cargando». Si arranca mientras se pregunta por la cuenta, es una canción como cualquier otra |
| El servicio de audio se cierra con la música en pausa | **Sí.** No se ha cortado nada | No se avisa. Al reanudar, sigue por donde iba, y `PlayerEngine.needsNewQueue` dice que antes hay que cargar |
| MusicKit no entiende los datos de la canción | No, pero decía «no disponible» | Se dice que no se ha podido y se apunta el error de verdad |
| Código 6, «Failed to prepare to play», o sin texto | No. Límite de dispositivos o canción que no existe | No se repite. El mensaje nombra las dos. Si había más tarjetas que probar (el botón de un artista), se prueba una más y ya está |
| 3059 o 3062, si algún día llega dentro del error | No | No se repite ni se prueba otra cosa. «Ya suena en otros dispositivos» |
| Sin conexión | No | Se mira al fallar, antes que la suscripción y con un tope de 1,5 s. «No se ha podido conectar» |
| Código 1, o canción que Apple no ofrece | No | «Apple Music no ofrece esto» |
| 12 s de verdad sin sonar | No | No se repite: así puede verse también el límite de dispositivos. Se piden las dos comprobaciones. Con más tarjetas, también una más |
| El servicio se cierra sonando o cargando | No | Igual que antes: cargando se rehace una vez; sonando se avisa, también con una emisora y aunque el sistema diga antes que se ha parado. Ahora dice qué ha pasado |
| Suena la de al lado porque Apple ha quitado la pedida | No | Igual que antes |
| Una página, tarjeta o lista sin nada reproducible (`LivePageSource`) | No es del motor | Sin cambios: enseña el fallo de la página, y si no lo hay, el mensaje general |

Cada motivo, el servicio cerrado y la canción sin reconocer, tiene un solo intento por orden: como mucho son tres colas, y nunca un bucle. Pulsar otra cosa o pausar anula el que esté esperando; al reanudar sigue desde el mismo sitio.

Que el sistema diga «suena» no basta para dejarla: al cambiar de canción lo sigue diciendo unos milisegundos por la de antes. `StartDoubt` mira el reloj, que en la nueva no puede llevar más tiempo del que hace que se pidió. En una emisora no hay reloj fiable, y cuenta que siga sonando cuando lo de antes ya se ha callado.

**Varias «siguiente» seguidas.** La última orden puede tardar en volver una carga entera con la canción pedida ya sonando por las anteriores, y hasta entonces se decía que cargaba. Ahora basta con que su reloj corra medio segundo seguido (`watchClock`), más que el mayor adelanto falso visto. Solo cambia lo que se enseña: el plazo, el reintento y dar la orden por buena siguen esperando a que vuelva. Con el servicio de mentira, seis pulsaciones pasan de 1,3 s de retraso a menos de 0,65. Con cuatro eran 0,37 y se quedan igual: acortarlo más sería fiarse de un adelanto falso.

**Pausar mientras carga otra canción.** La orden de sonar no se puede parar, y el sistema puede seguir diciendo «suena» por la canción de antes. Eso se tomaba por alguien que reproducía desde fuera, y al acabar de cargar ya nadie la callaba. Mientras quede una orden sin volver (`ordersOut`), `PauseWatch` no se cree que suena hasta que el sistema ha dicho antes que no y lo mantiene 0,3 s: la orden vuelve a la vez que empieza a sonar y se calla ahí, y lo que se pide con las teclas sigue después. Tampoco se pide otra vez ni se avisa.

**Reanudar con la canción recién movida.** Pausar, «siguiente», mover la barra y sonar, todo en un par de décimas. El sistema dijo durante unos 150 ms que la canción nueva iba por el segundo 0, y desde ahí se esperaba oírla. Sonó en el 80, donde se había pedido, no se reconoció, y la barra estuvo doce segundos cargando hasta dar `timedOut` con la música puesta. Al reanudar no se pide ningún sitio, así que ahora vale que avance de seguido por donde sea (`StartDetector`, `isAnywhere`). Salió el 1-1-2027 con el reproductor de Apple, en una de dos pasadas de `Scripts/queue-check.sh … saltos`, y estaba desde la 0.1.

**Órdenes muy seguidas.** Cuatro casos de la revisión final, todos con el servicio de mentira (`PlayerEngine`, `askedPlace` y `landing`):

- **«Siguiente», pausar y reanudar antes de que el sistema cambie de canción.** El sistema seguía en la de antes, se tomaba por un cambio desde fuera y se perdía el «siguiente», con un `notPlayable` falso. Ahora, mientras el salto no ha vuelto, y medio segundo más, seguir en la de antes no cuenta. Si al reanudar suena otra de la cola, se pone la pedida con una cola nueva. De 840 combinaciones de tiempos fallaban 124, y ahora ninguna.
- **El servicio se cierra justo al reanudar, con la canción recién movida.** Empezaba desde el principio: se usaba lo que decía el sistema, que aún era el segundo de antes. Ahora, el último sitio pedido.
- **Mover la barra en pausa.** Volvía atrás entre 150 y 380 ms por lo mismo. El sitio pedido manda hasta que el sistema lo confirma, o un segundo como mucho. Si en ese segundo la mueven desde fuera, la barra tarda ese segundo en enseñarlo.
- **El sistema pierde un salto con la canción sonando.** Eran doce segundos cargando, `timedOut` y silencio. Ahora se repite una vez y, si se vuelve a perder, sigue por donde va.

Y uno que salía al juntarlo con las colas en tres pasos: un «siguiente» que volvía tarde mandaba «sonar» a la cola nueva, aún cargando, y al mover la barra se oía el principio. Ya no lo manda (`shouldSound`).

## 3. El registro

Cada fallo, y cada vez que uno se arregla solo, deja una línea en el registro del sistema, también en la compilación de publicación:

```
/usr/bin/log show --last 1d --predicate 'subsystem == "app.presto.Presto" AND category == "Player"'
```

```
notPrepared [MPMusicPlayerControllerErrorDomain 6, entrada inesperada] · al pedirla · clic (repetida), 0.61 s · songs · no suena la 1 de 3, esperada la 1 de 3
```

Tipo de error, dominio y código, paso, orden y segundos, tipo de pista y cómo estaba el sistema. Sin títulos, números de canción ni datos de la cuenta; el texto que escribe Apple va tachado (`privacy: .private`). `player.recovered` en el panel, y nivel «notice» en el registro, son los que se han arreglado solos: «se pide otra vez», o «suena igual» si no ha hecho falta.

Los mismos están en **Visualización › Panel de rendimiento** (⇧⌘D), en «Fallos al reproducir»: los últimos 20, aparte de las medidas para que no los empujen fuera. Se pueden seleccionar y copiar.

## 4. Pruebas

Una por arreglo, con el reproductor de mentira y el reloj inyectado, en `PlayerEngineTests`, `PlayableTrackTests`, `PlayerCoordinatorTests`, `DisplayMapperTests` y `MetricsTests`. Se han quitado los arreglos, por rondas, y cada prueba ha fallado sin el suyo. Lo que hace `MusicKitBackend` (mirar la red, dejar pasar el error de los datos) no tiene prueba: crearlo arranca el reproductor del sistema.

### Con el reproductor de Apple, el 1-1-2027

`Scripts/queue-check.sh --con-mi-cuenta saltos`, en silencio y con siete canciones del historial. Cinco pasadas:

| Pasada | Resultado |
|---|---|
| 1 | 21 de 21 |
| 2 | Cortada en el tercer caso: la canción recién movida, de arriba |
| 3, 4 y 5, ya con ese arreglo | 21 de 21 las tres |

- **Pausar mientras carga otra** a los 10, 100 y 300 ms: no arranca sola ninguna vez. En la primera pasada, en una de las tres, la nueva se oyó entre una y dos décimas antes de callarse.
- **El servicio de audio se cerró solo** en la cuarta pasada, en pausa. No salió ningún aviso y al reanudar siguió por su sitio: en el panel quedó `player.recovered serviceInterrupted`.
- **Un parón de 2,2 s**, en pausa, en la primera pasada. No ha vuelto en las otras cuatro, y no se sabe de qué era: casi no gastó procesador.
- **Mover la barra antes de que suene la primera canción de la sesión** para la ventana de 0,6 a 1 s, en las cinco: `setCurrentPlaybackTime:` espera al servicio, que está cargando. Arreglado después, sin comprobar todavía con música: [fase-10-paron.md](fase-10-paron.md).

## 5. Límites y lo que no se ha comprobado

- **El reintento no se ha visto con música de verdad.** Que pedirla otra vez funciona sale del registro, de cuando lo hizo una persona o una prueba; los 0,5 s, de que lo más rápido visto son 0,42.
- **El texto «unexpected start item» se lee del error que llega a la app.** Se ha visto en el registro del sistema, no dentro de la app. Los textos de los códigos 1 y 2 sí llegaban en las pruebas de la fase 0, y es el mismo camino. Si este no llegara, no se repetiría nada y en el registro saldría `notLoaded` en vez de `notPrepared`.
- Un 3062 puede quedar detrás de un «unexpected start item», que llega antes de que Apple conteste. En ese caso hay una repetición, una sola.
- Si Apple cambia la pedida por otra versión y además quita otra de las cuatro de la ventana, se avisa aunque suene la buena: no hay cómo distinguirlo de que haya quitado la pedida.
- Una pausa desde fuera en el medio segundo de espera solo se ve si la canción ya había empezado. Si aún no sonaba, el sistema no cambia de estado y se pide otra vez.
- Si se reproduce desde fuera mientras carga una canción pausada, y el sistema no lo dice hasta que suena, al volver nuestra orden se calla también. Con el servicio de mentira vuelve a sonar sola, porque lo de fuera acaba de cargar después; con el de verdad no se ha visto. Y si entre que suena y vuelve la orden pasaran más de 0,3 s, se tomaría por algo de fuera: no ha pasado en doce pausas con el reproductor de Apple.
- Mover la barra en pausa y que el sistema pierda ese salto: al reanudar suena por donde estaba, y la barra lo dice. No se repite.
- Una pausa desde fuera en los 30 ms que siguen a mover la barra, antes de que se oiga, acaba en `timedOut`: no se distingue de un arranque que no llega. Ya pasaba.
- Por probar con música: si crear la cola sin decir por cuál empieza, cuando es la primera, evita la comprobación que falla. Ahorraría el medio segundo.
- Las canciones de la biblioteca sin equivalente en el catálogo fallaron 13 veces de 13, siempre en la primera orden de una app recién abierta, y también cargaban bien. Nunca se repitieron en el mismo proceso: deberían ir con este arreglo, sin comprobar.
- El efecto de la carátula que sigue cargando mientras ya suena **no comparte causa**: aquí no llega a sonar nada. No se ha tocado.
- Ventana del panel con fallos y mensajes nuevos: sin mirar en pantalla.

## 6. Deshacerlo

El reintento es `PlayerEngine.prepareAgain`, y decidir si hace falta, `StartDoubt`; sin ellos vuelve el aviso a la primera. El resto son condiciones sueltas en `confirm`, `sync` e `isAsked`.
