# Fase 9 — Limpieza de pruebas, autotest y restos

Rama `trabajo/fase-9-calidad`, sobre `556b929`. Todo con servidores y bibliotecas de mentira: **no se ha abierto la app, ni tocado ninguna cuenta, ni sonado nada**. Los números son los de la auditoría de calidad, pruebas y cierres de la que sale el encargo.

El comportamiento de la app solo cambia en el apartado 1. Lo demás son pruebas, autotest, documentos y código repetido.

## 1. La prueba inestable eran dos fallos de la app

`theFavoritesPlaylistIsFoundAsSoonAsItIsCreated` fallaba con el Mac cargado por dos caminos distintos, y en los dos la app tardaba en enterarse de algo que ya estaba en Apple:

| Qué pasaba | Qué hace ahora | Prueba que falla sin el arreglo |
| --- | --- | --- |
| Si la barra lateral estaba preguntando cuál es la playlist de favoritas, `refresh(force:)` no hacía nada: la respuesta volvía sin la recién creada y no se volvía a preguntar hasta el día siguiente | Se apunta, y si la que está en marcha vuelve sin nada se pregunta otra vez | `theFavoritesPlaylistIsFoundEvenIfItAppearsWhileBeingAskedFor` |
| `syncSoon()` con una sincronización a medias se apuntaba a ella, que podía haber leído la biblioteca antes del cambio: lo recién añadido o creado no salía hasta la vuelta siguiente, cinco minutos después | Espera a que acabe y vuelve a mirar (`LibrarySynchronizer.syncAfterCurrent`) | `aSyncAskedForWhileAnotherRunsReadsAgain` |

Repetidas sesenta veces seguidas con el Mac cargado (media de carga entre 10 y 32), ningún fallo. Antes del segundo arreglo, uno de sesenta.

## 2. Calidad

| N.º | Qué se ha hecho |
| --- | --- |
| 3 | Ya salían como saltadas sin los datos. Ahora no leen la carpeta hermana del repositorio: la de `PRESTO_FIXTURES_DIR`, con `fixtures/me` y `api-recon/raw` dentro |
| 4 | `PLAN.md` y `docs/MOTOR.md` remiten a rutas del repositorio y ya no a registros que no se publican |
| 9 | Las esperas a ciegas de «no ha pasado» (barra lateral, letra, páginas a medias, primer arranque, vídeo) son ahora puertas y condiciones. Lo de `LibraryPagesTests` no era cierto: compara entregas con el tiempo que de verdad ha pasado, y aguanta el Mac cargado |
| 10 | Los «sin probar» sueltos del autotest se cuentan, y con alguno ya no dice «Todo correcto» |
| 13 | Ya estaba hecho: el comentario de `PlayerBackend.swift` dice que `playbackTime` se usa fuera del hilo principal y que es una suposición |
| 15, 16, 17 | Un doble de `PageSource` (`EmptySource`), un servidor HTTP de mentira (target `HTTPTestSupport`) y las esperas, cada cosa en un sitio |
| 19, 20, 21 | Fuera la marca de arranque que nadie leía; cada `@unchecked Sendable` se explica o se ha quitado (`ExternalTokenProvider` lo necesita: sin él no compila); `countsInRelease` es `let` |
| 24 | Las partes del autotest son una lista. Un nombre mal escrito dice cuáles valen y no prueba nada |
| 25 | Un lector del árbol por `AXUIElement` y `NSView.descendants(of:)`. `SidebarElement` sigue aparte a propósito: entiende las listas de AppKit |
| 26 | `Duration.milliseconds`, `ScreenLock.isLocked` y `waitUntil` |

Quedan para después de la fusión, como decía el encargo: 22, 23 y 27.

## 3. Pruebas y cierres

| N.º | Qué faltaba probar, y cómo |
| --- | --- |
| pruebas 4 | La caída del proceso web y la negativa a abrir ventanas, con la página de mentira |
| pruebas 5 | Lo que une `AppEnvironment`: escrituras permitidas, borrado de carátulas, sesión de Ajustes y memoria. Para eso admite desde fuera la sesión y el borrado, y los cierres de memoria son una función aparte |
| pruebas 12 | Que se sueltan las páginas a más de seis pasos y el tope del ancho de los paneles |
| pruebas 13 | El nivel que sale de cada aviso de memoria del sistema |
| pruebas 14 | Las pruebas de medidas ya no vacían el búfer de todo el proceso; el tope se prueba en uno aparte (`Metrics.Buffer`) |
| cierres 3 | El autotest ya no indexa a ciegas la cola: si se queda corta, anota un FALLO y sigue |

## 4. Comprobado

`swift test` entero y la batería entera del autotest en Release y en segundo plano: ningún fallo. Quedan sin comprobar los atajos y los clics en la barra lateral, y elegir las órdenes del menú, que piden la app delante. `AppCore` compila también con `PRESTO_PUBLICA`.

Una prueba de `SidebarPrivacyTests` fallaba con el Mac cargado porque no esperaba a que se soltara lo de la cuenta anterior, y ahora espera.

## 5. Por validar

1. **`PRESTO_FIXTURES_DIR`.** Quien tenga las respuestas privadas junto al repositorio tiene que decirlo ahora con la variable; sin ella esas pruebas se saltan.
2. **Una comprobación de cambios de más** cuando se pide una con otra en marcha (por ejemplo al terminar el primer arranque). Son unas pocas peticiones.
3. **El autotest en segundo plano ya nunca dice «Todo correcto»**, porque los atajos y los clics en la barra lateral se quedan sin probar. Dice «Sin fallos, pero no está todo probado» y el código de salida sigue siendo 0.
