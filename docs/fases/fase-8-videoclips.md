# Fase 8: videoclips

Presto abre los videoclips en su propia ventana. Investigación, pruebas y construcción del 30 de diciembre de 2026.

**Estado:** construido y probado con datos de mentira. La app real todavía no ha abierto ningún videoclip: lo que hay de la
cuenta sale de un banco de pruebas aparte.

## Lo que se sabe

| Pregunta | Respuesta |
| --- | --- |
| ¿MusicKit nativo enseña vídeo en macOS? | No. Reproduce el audio de un videoclip, sin imagen |
| ¿Hay otra vía oficial? | Sí: MusicKit JS, la biblioteca web de Apple, en una vista web |
| ¿Reproduce el vídeo entero? | Sí, con la cuenta real: carga, avanza y salta |
| ¿Hay que iniciar sesión otra vez? | No: vale el token de usuario que el sistema da a la app |
| ¿Se ve la imagen? | Sí. Lo ha visto una persona en pantalla el 30-12-2026; las capturas no sirven para saberlo |
| ¿Con qué calidad? | Hasta 1920 × 820 en las pruebas. Muchos vídeos antiguos solo están en 640 × 360 |

## MusicKit nativo

Mirado en el SDK 27.3 (`MusicKit.swiftmodule/arm64e-apple-macos.swiftinterface`):

- `MusicVideo` no es `PlayableMusicItem` en ninguna plataforma. `Track`, que sí lo es, tiene un caso `musicVideo`.
- `SystemMusicPlayer` no está disponible en macOS, y `openToPlay` tampoco (`MPMusicPlayerController.h`).
- No hay ninguna vista ni capa de vídeo.

Comprobado compilando: `Queue.Entry(Track.musicVideo(v))` se acepta; `MusicVideo` suelto, no.

Con la cuenta real, un videoclip como `Track.musicVideo` se prepara y se reproduce sin error, avanza y salta, pero el
sistema convierte la entrada en una canción: es solo el audio.

Personal de Apple ha dicho en su foro que no se puede con MusicKit
([694775](https://developer.apple.com/forums/thread/694775), 2021; [703520](https://developer.apple.com/forums/thread/703520) y
[709184](https://developer.apple.com/forums/thread/709184), 2022). En octubre de 2026 otros desarrolladores usan MusicKit JS dentro
de `WKWebView` en iOS ([849373](https://developer.apple.com/forums/thread/849373),
[849984](https://developer.apple.com/forums/thread/849984), [850001](https://developer.apple.com/forums/thread/850001)).

## La API

`music-videos` trae `previews` (un avance de 30 segundos), `url`, `has4K` y `hasHDR`; `library-music-videos`, no. Ningún atributo
documentado da la dirección del vídeo entero.

## Qué permite la licencia

El [acuerdo de desarrollador](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/), en el apartado
3.3.6(D), solo deja reproducir el contenido con MusicKit o MusicKit JS, y no deja descargarlo ni modificarlo. MusicKit JS se
usa tal como lo sirve Apple: se carga de su servidor, sin copiarlo en la app ni mezclarlo con otro código.

## Cómo lo hacen otros

- **Música, de Apple:** ventana de vídeo aparte, con la opción de dejarla siempre encima, y cola que mezcla canciones y vídeos
  ([guía](https://support.apple.com/en-sa/guide/music/mus3a4e3959/mac)).
- **[Cider 1](https://github.com/ciderapp/Cider) y [Ampcast](https://github.com/rekkyrosso/ampcast):** MusicKit JS con su contenedor de vídeo.
- **[Sidra](https://github.com/wimpysworld/sidra):** envuelve music.apple.com.
- **[cider-swiftui](https://github.com/lockieluke/cider-swiftui):** MusicKit JS en `WKWebView`; está abandonado.

## Pruebas con la cuenta real

Banco de pruebas aparte, fuera del repositorio, con los videoclips de la biblioteca. El Mac silenciado y la ventana aparcada en una
esquina. Las peticiones del banco son solo GET, pero MusicKit JS hace además las suyas al reproducir (ver «Historial»).

### Sesión

1. Se carga una página mínima con `https://music.apple.com/` como origen y el MusicKit JS de Apple.
2. `configure` con el token de la app; después, `music.musicUserToken` con el que da `MusicUserTokenProvider`.
3. `music.me()`. Sin esta llamada MusicKit JS cree que la cuenta es de la tienda `us` y, si es de otra, `setQueue` falla con
   `CONTENT_EQUIVALENT`.

La vista no guarda nada en disco (`WKWebsiteDataStore.nonPersistent()`) y los tokens se pasan como argumentos.
`musicUserToken` está en el código de MusicKit JS, no en la documentación que he leído: si Apple lo cambia, habría que iniciar
sesión en la vista web.

### Reproducción

- `previewOnly` es `false` y la duración es 229,5 s; la API dice 229,44.
- Pasa del segundo 60: tras saltar a 75, a los 5 segundos va por 79,9.
- El vídeo mide 638 × 358. En la primera pasada, 845 fotogramas contados y ninguno perdido.
- De pedirlo a que avanza, entre 2,5 y 3,2 s, con otros agentes compilando: no vale como medida de tiempo.

### La imagen

| Prueba | Avance de 30 s, sin protección | Vídeo entero, protegido |
| --- | --- | --- |
| Captura de la ventana | Negra | Negra |
| Foto de la propia vista (`takeSnapshot`) | Se ve la imagen | Lisa, sin imagen |

La captura de la ventana no recoge ningún vídeo, tampoco el que no está protegido. La foto de la vista sí recoge el que no lo
está. Encaja con que la protección anticopia impida fotografiar el vídeo entero, así que ninguna prueba automática puede decir si
se ve. **Lo ha comprobado una persona mirando la pantalla el 30-12-2026:** se ve el videoclip, y no notó saltos.

### Calidad

Lista de calidades que entrega Apple para los seis videoclips de la biblioteca que tienen número de catálogo:

| Vídeos | Calidades | La mejor | Qué se reproduce |
| --- | --- | --- | --- |
| 4, de 2008 y 2010 | 4 | 638 × 358 o 640 × 360 | La mejor, desde el principio |
| 1, con fecha de 2010 | 12 | 1920 × 820 | 1466 × 626 al empezar y 1920 × 820 antes de 10 s |
| 1, de 2023: un tráiler de 22 segundos | 12 | 1920 × 816 | 1468 × 624 al empezar y 1920 × 816 a los 10 s |

- El tamaño de la ventana no influye: con 480, 960 y 1600 puntos de ancho acaba en 1920 × 820.
- `music.bitrate` no cambia el vídeo, y en el código de MusicKit JS no se ha visto otro ajuste de calidad. No hay nada que forzar.
- Las calidades de 1172 puntos de ancho o más piden HDCP («TYPE-0»). En la pantalla del portátil funcionan; en una externa no se ha probado.
- Ninguno de los seis está en 4K, así que no se sabe si llega por esta vía. No se ha encontrado una cifra oficial de Apple.

### Límite de dispositivos (3062)

Apple limita cuántos dispositivos pueden sonar a la vez con una cuenta. Al pasarse, MusicKit JS da `UNKNOWN_ERROR` con
`failureType` 3062 y el vídeo no empieza. Salió doce veces con vídeos distintos en una serie de pruebas seguidas.

| Prueba | Arrancó |
| --- | --- |
| Otra vista con el mismo almacén de datos | 4 de 4 |
| Otra vista con un almacén nuevo | 1 de 2 (la otra, 3062) |
| Cambiar de vídeo en la misma vista | 2 de 2 |

Encaja con que cada almacén nuevo cuente como otro dispositivo, y con que el anterior siga contando un rato: en una prueba falló hasta
unos 60 s después de pararlo y arrancó a los 90. Por eso el motor usa un solo almacén mientras Presto está abierto.

No se sabe cuántos dispositivos permite Apple ni si el motor nativo cuenta como otro. A la misma hora, otra prueba con el motor nativo
y la misma cuenta recibió también el 3062. **No hay que lanzar pruebas de reproducción a la vez ni muchas seguidas.** Las pruebas con la
cuenta se pararon por esto a las 15:00.

### Historial

MusicKit JS avisa a Apple de lo que se reproduce. Después de las pruebas, el historial de vídeos de la cuenta tenía seis entradas, cuyos
años coinciden con los seis vídeos probados; no se miró antes, así que no es seguro que las pusieran las pruebas. Con
`privateEnabled: true` al configurar, MusicKit JS marca la escucha como privada; falta comprobar que así no queda en el historial.
Presto lo usa solo en `video-check.sh`. En el uso normal el vídeo queda en el historial, como en Música.

### Memoria

Huella de la app más sus procesos de WebKit, en MB. El banco no carga la interfaz de Presto.

| Momento | Total |
| --- | --- |
| Antes | 34–38 |
| Motor web listo, sin vídeo | 97–105 |
| Vídeo en ventana, unos 30 s después de empezar | 156–168 |
| En pausa | 153–155 |
| Vista destruida, a los 10 s | 48–51 |
| Vista destruida, a los 30 s | 41 |

Al destruir la vista desaparecen los procesos de contenido y de red. Queda el de GPU, con 13–15 MB.

### Con el motor nativo

- Una canción nativa en pausa sigue igual al abrir un vídeo, y al cerrarlo se reanuda donde estaba.
- **Los dos pueden sonar a la vez:** si se reanuda la canción con el vídeo en marcha, los dos avanzan. El sistema no pausa ninguno,
  así que lo hace Presto: al reproducir el vídeo pausa el motor nativo, y al reanudar el nativo pausa el vídeo.
- El vídeo publica su título y su estado en `navigator.mediaSession`.
- El audio nativo de un videoclip ocupa 153–154 MB: 67–70 la app y 84–86 `RemotePlayerService`. Cada app que usa el motor nativo tiene
  su propio `RemotePlayerService`; viendo solo vídeo web no aparece ninguno. `MemoryProbe` los suma todos, también los de otras apps.

## Lo construido

| Pieza | Qué hace |
| --- | --- |
| `VideoEngine` (módulo nuevo) | Vista web con MusicKit JS y el puente de estados y órdenes. Es lo único que usa WebKit |
| `PrestoUI/Video` | La ventana, los controles y su menú. No sabe quién reproduce |
| `AppCore/Video` | Une las dos, resuelve el número de catálogo y reparte el sonido con la música |
| `Scripts/video-check.sh` | Prueba con la cuenta: avance, calidad y memoria. Escrita y sin ejecutar |

- **Dónde se abren:** al pulsar un videoclip en Vídeos musicales, en la página de un artista o en la búsqueda, y con doble clic o Intro en
  una lista de canciones. Los que no se pueden reproducir no son botones, y los vídeos que suben los artistas tampoco.
- **Número de catálogo:** MusicKit JS solo reproduce por ese número. Se usa el que venga en la respuesta; si no, se pide
  `/v1/me/library/music-videos/{id}/catalog`. Si Apple dice que en esa tienda es otro, se busca con `filter[equivalents]` una vez.
- **Sonido:** abrir un vídeo pausa la música, y si la música empieza, se pausa el vídeo. Al cerrar, la música no se reanuda sola. El
  volumen es el mismo que el de la barra del reproductor y va en los dos sentidos: se mueva donde se mueva, cambian los dos.
- **Memoria:** la vista web se crea al abrir el primer vídeo y se destruye al cerrar la ventana.
- **Fallos:** cada uno con su frase, «Reintentar» y «Abrir en Música». «Reintentar» usa la sesión de ese momento, y vuelve a cargar la página,
  en la misma vista y con el mismo almacén, si ha cambiado algún token, si MusicKit JS no se llegó a descargar o si se cerró su proceso.
- **Cuenta:** al cerrar la sesión o cambiar de cuenta se para la música, se vacía la cola y se cierra la ventana de vídeo.
- **La cola no mezcla canciones y vídeos.** Antes, un videoclip dentro de un álbum o de una lista entraba en la cola como una canción más;
  ahora «Reproducir» se lo salta y hay que pulsarlo.

### Coste sin abrir ningún vídeo

App real en primer plano, tres arranques de cada versión, memoria de la app en MB (el proceso de audio no se cuenta: había otras apps
usándolo):

| Momento | Antes (`e1db7bd`) | Con la ventana de vídeo |
| --- | --- | --- |
| Tras arrancar | 47–48 | 48–51 |
| Tras navegar | 73 | 74 |

### Componentes

Del sistema: `Window`, `openURL` para «Abrir en Música», `ContentUnavailableView`, `Slider`, `Toggle`, menús y cristal. La
barra de controles es propia, porque `AVPlayerView` solo funciona con `AVPlayer` y el vídeo está en una página web.

AppKit, en dos sitios propios:

- `VideoEngine.swift`: `WKWebView`. La configuración de la `WebView` de SwiftUI no tiene en macOS cómo permitir que un vídeo empiece sin
  un clic dentro de la página (`mediaTypesRequiringUserActionForPlayback`), y aquí el clic es fuera.
- `VideoSurface.swift`: mete esa vista en la ventana, y pide y lee la pantalla completa, que SwiftUI no ofrece en macOS.

Y dos piezas que ya usaban otras ventanas: `WindowLevelSetter`, la del minirreproductor, para «Mantener siempre encima» (el `windowLevel` de
las escenas solo se aplica al abrir la ventana), y `WindowVisibilityReader`, para saber si se ve.

### Accesibilidad

- El vídeo se lee como un elemento con título, artista y estado; su acción es reproducir o pausar. Todos los controles tienen nombre.
- Los controles se esconden a los tres segundos de reproducir sin mover el ratón. Con VoiceOver o Control por botón no se esconden nunca,
  y al pulsar el tabulador vuelven.
- Teclado: Espacio, flechas (10 segundos), ⌘ y flechas arriba o abajo (volumen). Todo está también en el menú Controles.
- Con «Reducir movimiento», los símbolos de reproducir y del altavoz cambian con un fundido en vez del efecto del sistema. Lo demás ya eran
  fundidos.
- Los controles y el aviso de fallo siguen el tamaño de texto de la app (⌘+ y ⌘−). Al 200 % caben en el tamaño mínimo de la ventana.
- En reposo no hay trabajo por fotograma: la línea de tiempo se repinta una vez por segundo, y nada si la ventana no se ve.
- No se ha escuchado con VoiceOver real: la prueba automática lee los elementos que recibiría.

### Arreglos tras la verificación

Una revisión independiente encontró estos fallos. Cada uno tiene su prueba, que falla sin el arreglo. Todo está comprobado con datos de
mentira, no con la cuenta.

| Qué pasaba | Ahora |
| --- | --- |
| Con la ventana abierta se seguían usando los tokens viejos | Se carga otra vez la página con los nuevos |
| Sin red al abrir, «Reintentar» esperaba una biblioteca que nadie pedía, y el aviso era el genérico | La vuelve a pedir, y dice que no hay conexión |
| El volumen solo iba del vídeo a la barra | Va en los dos sentidos |
| Una tarjeta a medio cargar interrumpía el vídeo | Dar a reproducir al vídeo la cancela |
| Al cerrar la sesión seguían la música, la cola y el vídeo, y quedaban las imágenes en el disco | No queda nada |
| «Mantener siempre encima» no hacía nada con la ventana ya abierta | Se aplica en el acto |
| La ventana no seguía el tamaño de texto y su línea de tiempo se repintaba tapada | Lo sigue, y se para |
| VoiceOver decía por dónde iba el vídeo, pero no cuánto dura, y saltaba de diez en diez segundos | Dice las dos cosas y salta como en las canciones: de 5 en 5, y más en los largos |
| «Siguiente», o una canción de la cola, sonaba y una tarjeta a medio cargar la quitaba | La cancela cualquier orden que cambie lo que suena |

Si al volver a la app no se sabe si la cuenta es otra (las que no tienen emisora personal), no se corta lo que suena: puede ser solo un
token renovado.

En el minirreproductor y la barra: Escape cierra lo que haya abierto en el minirreproductor, primero el volumen y luego la cola o la letra,
que ya no dejan el hueco de una barra que allí no hay, como tampoco la letra a pantalla completa; VoiceOver dice y ajusta la posición
igual en la barra, el minirreproductor, la letra a pantalla completa y el vídeo; el «…» de la barra se apaga mientras carga una tarjeta y
no ofrece ir a la página que ya se ve; y la cola se abre por lo siguiente aunque quepa entera. Cuando ya ha sonado todo, se abre por el
final del historial y dice que no hay nada a continuación.

### Cómo quitarlo

Quitar `VideoScene` y `.opensVideos` de `PrestoScene.swift`, y devolver `nil` en `DisplayMapper.playable(_:)`: los vídeos vuelven a no hacer
nada al pulsarlos. Después se pueden borrar `VideoEngine`, `PrestoUI/Video` y `AppCore/Video`.

## Sin comprobar

- **La app real con un videoclip:** que arranque, su memoria con el vídeo abierto y al cerrar, y el reparto de sonido con el motor nativo de
  verdad. Se mide con `Scripts/video-check.sh --con-mi-cuenta`, sin nada más sonando con la cuenta.
- Que el almacén compartido evita el 3062 en la app: solo se ha visto en el banco.
- Que la escucha privada no deja rastro en el historial.
- En la ventana de vídeo, con la app delante: Espacio desde el menú, que «Mantener siempre encima» la deje de verdad sobre otras apps (solo se ha
  leído su nivel) y el paso a pantalla completa.
- Si la app Música enseña con más calidad los vídeos que aquí solo llegan a 640 × 360.
- Un videoclip moderno completo: el único de 2023 es un tráiler, y los demás son de 2008 a 2010.
- Vídeos en 4K y pantallas externas.
- Imagen en imagen con la ventana delante. Con la ventana aparcada, el vídeo dice que no la admite.
- Qué enseña «Ahora suena» y a quién obedecen las teclas multimedia.
- El enlace `music://` a un videoclip: abriría la app Música del usuario.

## Lo que falta

- Cola que mezcle canciones y vídeos.
- Imagen en imagen y AirPlay: la vista web permite AirPlay, pero no hay botón ni se ha probado.
