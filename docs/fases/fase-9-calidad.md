# Fase 9 — Limpieza de pruebas, autotest y restos

Rama `trabajo/fase-9-calidad`, sobre `556b929`. Todo con servidores y bibliotecas de mentira: **no se ha abierto la app, ni tocado ninguna cuenta, ni sonado nada**. Los números son los de la auditoría de calidad, pruebas y cierres de la que sale el encargo.

El comportamiento de la app solo cambia en los apartados 1 y 4. Lo demás son pruebas, autotest, documentos y código repetido.

## 1. La prueba inestable eran dos fallos de la app

`theFavoritesPlaylistIsFoundAsSoonAsItIsCreated` fallaba con el Mac cargado por dos caminos distintos, y en los dos la app tardaba en enterarse de algo que ya estaba en Apple:

| Qué pasaba | Qué hace ahora | Prueba que falla sin el arreglo |
| --- | --- | --- |
| Si la barra lateral estaba preguntando cuál es la playlist de favoritas, `refresh(force:)` no hacía nada: la respuesta volvía sin la recién creada y no se volvía a preguntar hasta el día siguiente | Se apunta, y si la que está en marcha vuelve sin nada se pregunta otra vez | `theFavoritesPlaylistIsFoundEvenIfItAppearsWhileBeingAskedFor` si aún no se sabía nada, y `…AskedForAgain` si ya se sabía que no la había |
| `syncSoon()` con una sincronización a medias se apuntaba a ella, que podía haber leído la biblioteca antes del cambio: lo recién añadido o creado no salía hasta la vuelta siguiente, cinco minutos después | Espera a que acabe (`LibrarySynchronizer.currentFinished`), comprueba otra vez de quién es la cuenta y vuelve a mirar | `aSyncAskedForWhileAnotherRunsReadsAgain` |

Esa espera abría un hueco: si el Mac cambiaba de cuenta mientras tanto, la segunda sincronización leía la biblioteca nueva dentro de la anterior. Por eso se comprueba la cuenta también después de esperar, y el aviso de que el token es otro pregunta de quién es sin aguardar a la que está en marcha, que si la cuenta ha cambiado se cancela. Lo prueba `anAccountThatChangesDuringTheWaitIsCheckedBeforeReading`, con respuesta a la primera y sin ella; falla si se quita cualquiera de las dos cosas.

Repetidas sesenta veces seguidas con el Mac cargado (media de carga entre 10 y 32), ningún fallo. Antes del segundo arreglo, uno de sesenta.

## 2. Calidad

| N.º | Qué se ha hecho |
| --- | --- |
| 3 | Ya salían como saltadas sin los datos. Ahora no leen la carpeta hermana del repositorio: la de `PRESTO_FIXTURES_DIR`, con `fixtures/me` y `api-recon/raw` dentro |
| 4 | `PLAN.md` y `docs/MOTOR.md` remiten a rutas del repositorio y ya no a registros que no se publican |
| 9 | Las esperas a ciegas de «no ha pasado» (barra lateral, letra, páginas a medias, primer arranque, vídeo) son ahora puertas y condiciones. Lo de `LibraryPagesTests` no era cierto: compara entregas con el tiempo que de verdad ha pasado, y aguanta el Mac cargado |
| 10 | Los «sin probar» sueltos del autotest se cuentan, y con alguno ya no dice «Todo correcto» |
| 13 | Ya estaba hecho: el comentario de `PlayerBackend.swift` dice que `playbackTime` se usa fuera del hilo principal y que es una suposición |
| 15, 16, 17 | Un doble de `PageSource` (`EmptySource`), un servidor HTTP de mentira (target `HTTPTestSupport`) y una espera por condición en cada target (`eventually`), contada en vueltas y no en segundos. Quedan bucles sueltos dentro de algunas pruebas, que no son ayudantes |
| 19, 20, 21 | Fuera la marca de arranque que nadie leía; cada `@unchecked Sendable` se explica o se ha quitado (`ExternalTokenProvider` lo necesita: sin él no compila); `countsInRelease` es `let` |
| 24 | Las partes del autotest son una lista. Un nombre mal escrito dice cuáles valen y no prueba nada |
| 25 | Un lector del árbol por `AXUIElement` y `NSView.descendants(of:)`. `SidebarElement` sigue aparte a propósito: entiende las listas de AppKit |
| 26 | `Duration.milliseconds`, `ScreenLock.isLocked` y `waitUntil`. Las dos últimas no existen en la compilación de publicación, y `comprueba-publicacion.sh` rechaza un ejecutable que pregunte por la pantalla bloqueada |

Quedan para después de la fusión, como decía el encargo: 22, 23 y 27.

## 3. Pruebas y cierres

| N.º | Qué faltaba probar, y cómo |
| --- | --- |
| pruebas 4 | La caída del proceso web y la negativa a abrir ventanas, con la página de mentira |
| pruebas 5 | Lo que une `AppEnvironment`: escrituras permitidas, borrado de carátulas, sesión de Ajustes y memoria. Para eso admite desde fuera la sesión y el borrado, y los cierres de memoria son una función aparte. El de la base de datos se nota en lo que ocupan sus consultas guardadas |
| pruebas 12 | Que se sueltan las páginas a más de seis pasos y el tope del ancho de los paneles |
| pruebas 13 | El nivel que sale de cada aviso de memoria del sistema |
| pruebas 14 | Las pruebas de medidas ya no vacían el búfer de todo el proceso; el tope se prueba en uno aparte (`Metrics.Buffer`) |
| cierres 3 | El autotest ya no indexa a ciegas la cola: si se queda corta, anota un FALLO y sigue |

## 4. La cola que se quedaba abierta sin verse

La comprobación `panelFlips` del autotest fallaba a ratos, también en `556b929`. No era la medida: es un fallo de la app al abrir y cerrar la cola varias veces en menos de lo que dura su animación. El inspector del sistema contesta «abierta» con la columna ya recogida, y a veces manda después un «cerrada» que la app tomaba por el usuario arrastrando el borde. Quedaba el botón marcado sin panel, o la cuenta cambiada.

`PanelPresentation` mira ahora si la columna está dentro de la ventana. Si no lo está, espera 0,4 s a que todo se pare; si sigue fuera, la cierra, espera su respuesta y la vuelve a abrir. Cerrar y abrir sin esperar entre medias es justo lo que la deja escondida. Solo lo intenta una vez por orden.

| Ráfagas de once cambios (60, 80 y 100 ms) | Acaban mal |
| --- | --- |
| Antes | 3 de 120: 2 sin verse y 1 cierre falso, que además dejó la cuenta cambiada en todas las siguientes |
| Ahora | 0 de 120 |

La lógica está en `PanelPresentationTests`; lo que hace el sistema, solo en el autotest.

## 5. Comprobado

`swift test` entero: 1.883 pruebas y ningún fallo en la última pasada. En la anterior, con el Mac cargado, falló `aNewKeystrokeCancelsThePreviousOne`, que compite con una respuesta de 0,2 s de reloj y no se ha tocado; repetida, pasa.

La batería entera del autotest, en Release y en segundo plano: 669 comprobaciones bien y un fallo, «inicio pintado tras el esqueleto», con la ventana tapada en ese momento. También sale a veces en `556b929`, y repetido dos veces pasa. Quedan sin comprobar los atajos y los clics en la barra lateral, y elegir las órdenes del menú, que piden la app delante. `AppCore` compila también con `PRESTO_PUBLICA`.

Sin ver funcionar: el aviso de que el relleno a pantalla completa queda sin probar, que pide la pantalla bloqueada. Y la compilación de publicación entera: se ha compilado `AppCore`, y la comprobación nueva del guion se ha probado con un ejecutable de muestra.

Una prueba de `SidebarPrivacyTests` fallaba con el Mac cargado porque no esperaba a que se soltara lo de la cuenta anterior, y ahora espera.

## 6. Por validar

1. **`PRESTO_FIXTURES_DIR`.** Quien tenga las respuestas privadas junto al repositorio tiene que decirlo ahora con la variable; sin ella esas pruebas se saltan.
2. **Una comprobación de cambios de más** cuando se pide una con otra en marcha (por ejemplo al terminar el primer arranque). Son unas pocas peticiones.
3. **El autotest en segundo plano ya nunca dice «Todo correcto»**, porque los atajos y los clics en la barra lateral se quedan sin probar. Dice «Sin fallos, pero no está todo probado» y el código de salida sigue siendo 0.
4. **La cola se vuelve a abrir sola** unas décimas después en el caso raro del apartado 4.
