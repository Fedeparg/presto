# Fase 7 — La primera vez que se abre Presto

Rama `trabajo/fase-7-primera-ejecucion`, sobre `9c86002`. Probado con `UIPreview` (un Mac y una cuenta de mentira), en segundo plano, y con pruebas unitarias. **No se ha abierto la app real, no se ha pedido ningún permiso, no se ha abierto Ajustes del Sistema ni se ha tocado ninguna cuenta.**

Hasta ahora solo había abierto la app su autor, con la cuenta ya autorizada. La versión 0.1 la va a abrir gente con un Mac limpio: nadie debe quedarse ante una ventana vacía sin saber por qué.

---

## 1. Estados: antes y después

«Antes» es lo que decía el código, no algo que se haya visto en un Mac limpio.

| Situación | Antes | Después |
| --- | --- | --- |
| Permiso sin decidir | El diálogo del sistema salía solo, con la primera petición, sin explicación | Bienvenida: qué es Presto, para qué pide permiso y que nunca pide la contraseña. El diálogo sale al pulsar «Continuar» |
| Permiso denegado | Páginas con «No se ha podido cargar», icono de red y un Reintentar que no arreglaba nada | Explicación, «Abrir Ajustes del Sistema» (panel Multimedia y Apple Music) y «Volver a comprobar». También se comprueba solo al volver a Presto |
| Permiso restringido | Igual que denegado | Pantalla propia: lo decide quien administra el Mac. No ofrece Ajustes, que no serviría |
| Mac sin sesión de Apple | Páginas con error y Reintentar | «No hay cuenta de Apple Music», con «Abrir Ajustes del Sistema» (cuenta de Apple) y «Reintentar» |
| Aviso de privacidad de Apple Music sin aceptar (nunca se abrió Música) | Error genérico | «Termina de configurar Apple Music», con «Abrir Música» y «Reintentar» |
| Sin suscripción | No se sabía hasta intentar reproducir | Se dice al conectar, con lo que se puede usar, y «Continuar». Si Apple niega hasta la tienda, el texto no promete el catálogo: avisa de que puede no cargar |
| Sin red en el primer arranque | Cada página con su error | Una sola pantalla con «Reintentar», que vuelve a pedirlo todo |
| No se consigue el token de la app (o Apple contesta mal) | Error genérico en cada página | «Apple Music no ha respondido», con «Reintentar» y la sugerencia de buscar una versión nueva |
| Biblioteca vacía | Álbumes y artistas decían «Aquí todavía no hay nada.»; Canciones enseñaba título y cabeceras; Inicio, solo el título | Todas lo dicen |
| Primera sincronización | Sin señal ninguna: el avance se recibía y se tiraba | Aviso en la barra de herramientas: anillo de avance y «Canciones: 1.200 de 3.050» (la etiqueta y la ayuda dicen «Sincronizando tu biblioteca»). Si se corta, «en pausa» y «Reintentar». No tapa la página ni el panel, y con la letra a pantalla completa se esconde |
| Sesión cerrada en Ajustes | Barra sin cuenta y páginas con un Reintentar inútil; para volver había que ir a Ajustes | Pantalla «Has cerrado la sesión en Presto» con «Iniciar sesión» |

Quien ya ha entrado alguna vez no ve nada de esto ni espera: la ventana aparece como siempre, y que siga habiendo permiso se mira después del primer fotograma y fuera del hilo principal. Si se ha quitado, la app se ve un momento y enseguida sale la explicación. Sin red o sin token se enseña lo guardado.

## 2. Cómo está hecho

| Pieza | Dónde | Qué hace |
| --- | --- | --- |
| `FirstRunModel` | `PrestoUI/Onboarding` | La lógica de estados. Todo lo que pregunta al sistema va inyectado (`FirstRunProbes`) |
| `FirstRunScreen` | `PrestoUI/Onboarding` | `ContentUnavailableView`, `ProgressView` y botones estándar; los enlaces, con `openURL` |
| `FirstRunGate` | `PrestoUI/Onboarding` | Envuelve la ventana principal y pone el aviso de sincronización en su barra de herramientas |
| `FirstRunLive` | `AppCore/Account` | Enchufa MusicKit, el cliente y la biblioteca |

Decisiones:

- **El permiso solo se pide desde la bienvenida.** Con el permiso sin decidir, las peticiones fallan con `MusicAccessUndecided`, que no cuenta como sesión cerrada y por tanto no borra nada.
- **El permiso se consulta fuera del hilo principal.** Al sistema le cuesta de 13 a 27 ms cada vez (medido en un programa suelto, no en `Presto.app`) y se pregunta al abrir y cada vez que se vuelve a la ventana. Nunca se espera la respuesta, tampoco la primera vez: ver [Abrir la primera vez no espera al permiso](#abrir-la-primera-vez-no-espera-al-permiso).
- **Una playlist que está en la lista y da 404 no cuenta como biblioteca sin leer.** Se sigue pidiendo en cada vuelta, pero el aviso de sincronización no vuelve a salir por ella.
- **La suscripción se mira al conectar** (primera vez, tras iniciar sesión y al recuperarse de un fallo), no en cada arranque: no retrasa el caso normal.
- **Un fallo de red no tapa la app a quien ya tiene datos guardados.**
- **El aviso atrasado de sesión cerrada no cuenta.** Olvidar la cuenta tarda; si mientras tanto se ha vuelto a entrar, no se avisa.

Fuera de `PrestoUI/Onboarding` y `AppCore/Account` se ha tocado (importa al mezclar):

| Archivo | Qué |
| --- | --- |
| `AppCore/PrestoScene.swift` | La puerta alrededor de `RootView` |
| `AppCore/AppEnvironment.swift` | Crear el `FirstRunModel` y usar `SystemUserTokens` |
| `AppCore/Library/LibraryService.swift` | Avisos de avance y de sesión; olvidar la pausa al cerrarse |
| `AppCore/Library/AccountIdentity.swift` | `UserTokenWatch.isClosed` |
| `AppCore/Pages/ErrorText.swift`, `AppCore/Resources/es.lproj` | El texto del permiso sin decidir y el nombre del panel en español |
| `LibrarySync/SyncRun.swift`, `Store/Library/LibrarySyncState.swift`, `Store/Library/LibraryTransaction.swift` | Apuntar las playlists que Apple no encuentra |
| `PrestoUI/RootView.swift` | Una línea: avisar de que la letra ocupa toda la ventana |
| `PrestoUI/Pages/PageView.swift` | El aviso de página vacía en Inicio y Canciones |
| `PrestoUI/Support/L10n.swift`, `PrestoUI/Resources/*.lproj` | Las claves nuevas |
| `UIPreview/` | `PreviewFirstRun`, `FirstRunSelfTest` y sus enganches |
| `App/en.lproj`, `App/es.lproj` | El motivo del permiso, en los dos idiomas |

Cómo deshacer: quitar `FirstRunGate` de `PrestoScene.swift` devuelve la ventana de antes. El permiso seguiría sin pedirse solo, así que habría que revertir también el commit «El permiso ya no se pide solo».

## Accesibilidad

- El título de cada pantalla es un encabezado y se anuncia con VoiceOver al cambiar de estado.
- Si «Reintentar» o «Volver a comprobar» no sirven, en pantalla no cambia nada: se vuelve a decir lo que pasa. También con la sincronización en pausa. Volver a la ventana no dice nada.
- El botón principal responde a Retorno; todos son botones del sistema, alcanzables con el teclado.
- Las pantallas siguen el tamaño de texto de la app. Si no caben (200 % en la ventana mínima, 760 × 480), se desplaza la explicación y los botones se quedan abajo, a la vista.
- El aviso de sincronización va en la barra de herramientas y usa el tamaño de letra del sistema, como el resto de la barra: no crece con el de la app.
- El aviso de sincronización es un solo elemento con etiqueta y valor; se anuncia al empezar y al pararse, no con cada cifra.
- Solo colores y materiales del sistema; con «Reducir movimiento» no hay fundido.
- Textos en inglés y español, también el motivo del permiso que enseña el diálogo del sistema (`App/<idioma>.lproj/InfoPlist.strings`).

## 3. Pruebas

- `Tests/PrestoUITests/FirstRunTests.swift`: cada transición, incluido recuperar el permiso y la red, con un Mac de mentira.
- `Tests/AppCoreTests/FirstRunTests.swift`: el permiso no se pide solo, qué fallo lleva a qué pantalla, y la biblioteca y el cliente enchufados de verdad (avance, pausa, reintento, sesión cerrada, volver a tener sesión, sincronizar al entrar).
- `Tests/PrestoUITests/FirstRunLayoutTests.swift`: en una ventana que no se enseña, los botones caben al 100 y al 200 %, y el aviso de sincronización queda en la barra de herramientas.
- `Tests/PrestoUITests/FirstRunGateTests.swift`: la puerta montada de verdad. Se comprueba solo al volver a la ventana, la sesión cerrada o abierta desde Ajustes llega al modelo, se dice que reintentar no ha servido, y volver a la ventana no construye la app otra vez.
- `Tests/PrestoUITests/EmptyPageTests.swift`: Inicio, Álbumes y Canciones dicen que no hay nada dentro.
- Autotest, parte `firstrun`: cada pantalla y sus botones por accesibilidad, Retorno, sincronización, texto grande y biblioteca vacía. Los enlaces se apuntan en vez de abrirse.
- A mano: `PRESTO_FIRSTRUN=<welcome|permissionDenied|…|syncing|syncPaused>` y `PRESTO_LIBRARY_EMPTY=1` en `UIPreview`.

Visto ya con la pantalla encendida: el autotest `firstrun` pasa entero, y el aviso cabe en la barra en la ventana mínima (760 × 480) con la cola abierta, sin irse al menú de desbordamiento.

## 4. Sin comprobar: hace falta un Mac limpio

- Que el diálogo salga en español: la app compila y lleva los dos `InfoPlist.strings`, pero no se ha abierto.
- Cuánto tarda la consulta del permiso en `Presto.app`, que va firmada, y cuánto baja el arranque.
- El diálogo de permiso de verdad, y si un cambio en Ajustes se nota sin reiniciar la app (la pantalla sugiere salir y volver a abrir).
- Que los dos enlaces de Ajustes del Sistema y `music://` abran donde deben. Los identificadores de los paneles se han leído de las extensiones del sistema, sin abrirlas.
- Qué errores da MusicKit sin sesión de Apple o sin haber abierto Música nunca.
- Sin suscripción: qué contesta `MusicSubscription` y si la tienda, el catálogo y la búsqueda funcionan. **Con la tienda concedida, el texto de la pantalla dice que sí se puede explorar y buscar: es una suposición.**
- Cómo suena con VoiceOver.
- Los guiones de medición y de reproducción ya no provocan el diálogo si el permiso está sin decidir: hay que concederlo antes desde la app.

## Abrir la primera vez no espera al permiso

Rama `trabajo/fase-10-arranque-sin-ubicacion`, enero de 2027.

**Qué pasaba.** Sin nada guardado (la primera vez, o tras cerrar la sesión), `FirstRunModel` preguntaba por el permiso en el hilo principal y antes de pintar, para que el primer fotograma fuera ya la bienvenida. Es una llamada a otro proceso, `tccd`. Casi siempre tarda milisegundos, pero no tiene tope: si no contesta, Presto se queda abierto y sin ventana, como pasó con la ubicación ([fase-10-conciertos.md § 10](fase-10-conciertos.md#10-abrir-presto-no-espera-a-locationd)).

**Qué hace ahora.** Se pregunta igual de pronto, al crear el modelo, pero fuera del hilo principal. Hasta que contesta, `FirstRunModel.isUndecided` es verdad y la ventana sale con el fondo de la bienvenida, sin textos ni botones y sin montar la app. Lo primero que toca aparece sin animación. VoiceOver anuncia el título de lo que salga, menos «Conectando». Conectar sigue esperando a que se vea la ventana. Quien ya ha entrado alguna vez no pasa por aquí.

**Lo que se nota.** Si `tccd` tarda más que el primer fotograma, la ventana se ve vacía ese rato; antes salía más tarde y ya llena. Si no contesta nunca, se queda vacía, pero se puede mover, cerrar y salir de la app.

**Cómo deshacerlo:** revertir su commit.
