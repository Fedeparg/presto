# Fase 8 — Ajustes

Rama `trabajo/fase-8-ajustes`, sobre `b83ceab`. Probado con `UIPreview` (datos inventados), en segundo plano, y con pruebas unitarias. **No se ha abierto la app real ni se ha cerrado ninguna sesión de verdad.**

La cuenta de la barra lateral, «Ajustes…» del menú de la app y ⌘, abren la misma ventana. Solo tiene lo que Presto decide.

---

## 1. Qué hay

| Sección | Control | Preferencia | Efecto |
| --- | --- | --- | --- |
| Cuenta | Nombre, foto y «Cerrar sesión…» o «Iniciar sesión» | `account.signedOut` (nueva) | Apartado 3 |
| Tamaño del texto | Reducir, porcentaje, ampliar y «Tamaño real» | `textSizePercent` (la de siempre) | Las mismas órdenes que ⌘+, ⌘− y ⇧⌘0 |
| Carátulas | Carátulas animadas | `artwork.animated` (nueva; encendida) | Al apagarlas se sueltan los vídeos y no se piden más. Al encenderlas se vuelven a pedir en la página que se ve |
| Reproducción | Fundido entre canciones y su duración | `playback.crossfade`, `playback.crossfade.seconds` (nuevas; apagado, 6 segundos) | Añadido después: [fase-8-fundido.md](fase-8-fundido.md). No sale si el sistema no tiene la función |
| Biblioteca | Permitir cambios en la biblioteca | `library.editing` (nueva; encendida) | Quita o devuelve las órdenes de edición de los menús y de VoiceOver, sin reiniciar |
| Ventanas | Mantener delante el minirreproductor y el vídeo | `miniPlayer.staysOnTop`, `video.staysOnTop` (las de siempre) | Los mismos valores que cambian los menús de esas ventanas |

Los interruptores de carátulas y de biblioteca no tenían preferencia: solo se podían cambiar con una variable de entorno. Ahora cada uno vive en un `SwitchSetting`, que leen tanto la pantalla como quien hace el trabajo: no hay copia.

**Controles desactivados.** Si `PRESTO_ANIMATED_ARTWORK`, `PRESTO_ALLOW_LIBRARY_WRITES` o un modo automático (capturas, mediciones) fijan el valor, manda eso, el interruptor sale desactivado y debajo pone por qué. No se guarda nada, así que la siguiente vez vuelve lo elegido por el usuario. Cambia un detalle: `PRESTO_ANIMATED_ARTWORK=1` ahora también fija el valor, encendido.

## 2. Qué no hay, y por qué

| Preferencia | Por qué se queda fuera |
| --- | --- |
| Calidad de audio, sin pérdida, Dolby Atmos | Las decide Apple o el sistema, no Presto |
| `miniPlayer.hidesArtwork` | Es el tamaño de esa ventana y se cambia en su botón Más |
| `sidebar.pins.expanded` | Si una sección está plegada: estado de la vista |
| Ámbito de búsqueda | Se elige en Buscar, al lado del resultado |
| `player.volume` | Está en la barra del reproductor |
| `api.context` | Interno |
| Posición de las ventanas | La guarda el sistema |
| `PRESTO_MOTION_BRAKE`, `PRESTO_MOTION_MAXIMUM` y demás | Son para medir y probar |

## 3. Cerrar la sesión

No había ninguna orden para cerrarla. Lo que existía era la reacción de `LibraryService` a que el **sistema** se quedara sin sesión: olvidar la cuenta y borrar sus datos. La sesión es del Mac y Presto no puede cerrarla; sí puede dejar de usarla.

- «Cerrar sesión» guarda `account.signedOut`. `SessionUserTokens`, por debajo de `WatchedUserTokens`, contesta entonces lo mismo que el sistema cuando no hay sesión, y el borrado va **por el camino que ya había**. No se ha escrito otro.
- Hace falta guardarlo: si no, la sesión volvería sola en la siguiente petición. Por eso también hay «Iniciar sesión», que vuelve a usar la cuenta del Mac y descarga la biblioteca.
- Antes pregunta, con `confirmationDialog` y botón destructivo: «Se borrarán de este Mac la copia local de la biblioteca y los datos guardados de tu cuenta. En Apple Music no se borra nada, y la app Música sigue con la sesión iniciada».
- **Se borra:** la biblioteca local, las respuestas guardadas de la cuenta (`/v1/me/`) y la tienda. **No se borra:** las carátulas y las respuestas del catálogo guardadas en disco.
- **Lo que esté sonando no se para:** es del reproductor, que esta rama no toca.
- El texto de error «sin sesión» (`error.session`) ahora menciona Ajustes.

## 4. Cómo está hecho

Componentes del sistema: escena `Settings`, `openSettings()`, `Form` con `.formStyle(.grouped)`, `Section` con cabecera y pie, `LabeledContent`, `Toggle`, `Button`, `confirmationDialog`. Sin AppKit y sin `TabView`: cabe en una página.

| Archivo | Qué hay |
| --- | --- |
| `PrestoUI/Settings/SettingsScene.swift` | La escena. La declaran `PrestoScene` y `UIPreview` |
| `PrestoUI/Settings/SettingsView.swift` | La pantalla |
| `PrestoUI/Settings/SettingsModel.swift` | La cuenta, la confirmación y las explicaciones |
| `PrestoUI/Settings/SwitchSetting.swift` | Un interruptor guardado que se puede fijar desde fuera |
| `PrestoUI/Settings/AccountSession.swift`, `AppCore/Settings/AccountSession+Tokens.swift` | La sesión cerrada en Presto |
| `AppCore/Settings/LibraryEditingSwitch.swift` | Encender y apagar la edición en marcha |
| `PrestoUI/Navigation/AccountAvatar.swift` | La foto, sacada de `SidebarView` para usarla en los dos sitios |

Dos rodeos, los dos porque `AppCore/Library/` y `LivePageSource` no se podían tocar en esta rama:

- `LibraryEditor.isEnabled` no cambia después de crearse. Hay dos editores y se pone uno u otro, con un relevo de avisos. Si `isEnabled` leyera el interruptor, sobrarían el segundo editor y el relevo. Límite: varios cambios seguidos en el mismo instante, con avisos en medio, podrían repetir o perder alguno.
- `canEditLibrary` no avisa de sus cambios. La página que se ve se vuelve a montar al cambiar la edición.

Con la edición apagada, lo que impide escribir es el editor. El cliente de la API conserva el permiso con el que se abrió la app. Lo que ya se había pedido se termina de enviar.

## 5. Accesibilidad

- Todos los controles tienen nombre. En un formulario agrupado los interruptores se quedaban sin él: el autotest lo encontró, y ahora lo llevan puesto.
- La explicación de un control desactivado es también su ayuda para VoiceOver.
- Los textos usan estilos del sistema y siguen el tamaño de texto de Presto. La ventana se ensancha hasta 750 puntos al 200 %; al 100 % se ve entera sin desplazarse y ampliada se desplaza.
- Los interruptores y botones no crecen con el texto; a partir del 150 % se usa el tamaño siguiente del sistema.
- El cambio de porcentaje no se anima con «Reducir movimiento».

## 6. Pruebas

| Prueba | Resultado |
| --- | --- |
| `swift test` | 1.194 pruebas, todas pasan |
| Autotest `settings`, tres veces | Todo correcto las tres |
| Autotest entero | **Ninguna pasada ha salido limpia de una vez.** En la última, 494 comprobaciones bien y 18 mal, todas en «Barra en ventanas pequeñas» |
| Esa parte a solas (`player`), con el mismo ejecutable | Todo correcto |

Los 18 fallos coinciden con un tramo en el que el sistema no daba ninguna ventana a la accesibilidad («no está entre las 0 que da el sistema») y acaban cuando «la ventana vuelve a verse». Antes hubo otras dos pasadas:

- En la primera, 4 fallos. Dos eran de esta parte: la de las carátulas animadas simula un aviso de memoria que las apaga cinco minutos. Arreglado. Los otros dos (el frenado de las barras y los controles del vídeo que se esconden) pasaron a solas y no se han repetido.
- En la segunda, 25 fallos, todos en las carátulas animadas: el Mac estaba en modo de bajo consumo, que las apaga. Repetido a solas, igual; arreglado en la prueba, todo correcto con ese modo puesto.

Cómo repetirlo:

- `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=settings swift run -c release UIPreview`
- Capturas: `PRESTO_SETTINGS=1` con `PRESTO_SNAPSHOT`. Además, `PRESTO_SETTINGS_BOTTOM=1` (el final de la página) y `PRESTO_SETTINGS_CONFIRM=1` (la pregunta de cerrar sesión).

Al encender y apagar la edición, el sistema avisaba de una operación a mitad de otra en la lista de la barra lateral. El menú de las playlists ya no se pone y se quita: pregunta al abrirse.

Dos pruebas de `AnimatedArtworkWiringTests` ya fallaban en la base con el Mac en modo de bajo consumo. Ahora no dependen de cómo esté el Mac.

## 7. Lo que no se ha podido comprobar

- **La app real firmada:** su escena `Settings`, ⌘, pulsado de verdad y el nombre de la ventana. En `UIPreview` sí se abre con `openSettings()` y con la orden del menú, que lleva ⌘,.
- **Cerrar e iniciar sesión con una cuenta real.** Está probado con datos de mentira.
- **VoiceOver y el recorrido con el teclado, a mano.** El autotest lee nombres y valores y pulsa los controles por accesibilidad, no con el teclado.
- **La ventana activa.** Las capturas son en segundo plano y los interruptores salen grises, sin color de acento.
- **Un posible aviso doble de VoiceOver** al cambiar el tamaño del texto con Ajustes y la ventana principal abiertas: cada ventana lo anuncia.

## 8. Cómo deshacerlo

Revertir los commits de la rama, del último al primero. Quedarían sin uso las claves `artwork.animated`, `library.editing` y `account.signedOut`, que no molestan. **Si se había cerrado la sesión en Presto, al revertir vuelve a usarse la cuenta del Mac.**

Para quitar solo el cierre de sesión: `SessionUserTokens` y `AccountSession` en `AppEnvironment`, y el botón de `AccountSection`.
