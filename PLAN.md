# Presto — plan de implementación

Cliente de Apple Music para macOS, nativo, open source y rápido. «Presto» es el término musical para «muy rápido»; no puede llevar «Apple Music» en el nombre porque es marca registrada.

Estado: **fases 0 a 6 hechas y fusionadas en `main` el 30-12-2026, sin revisar todavía con la pantalla encendida.** Qué funciona, qué se ha medido y qué queda por decidir está en [docs/ESTADO.md](docs/ESTADO.md); el porqué de cada decisión, en [docs/fases/](docs/fases/README.md).

## 1. Qué se ha comprobado ya en este Mac

Prototipo en `../spikes/webkit-probe/main.swift`: una app mínima con un `WKWebView` oculto que carga el motor web de Apple.

| Comprobación | Resultado |
| --- | --- |
| FairPlay (DRM de Apple) disponible en el WebKit del sistema | Sí, las cuatro variantes de `com.apple.fps` |
| Motor MusicKit JS listo desde arranque en frío | 1,3 s |
| Búsqueda en catálogo | 140 ms |
| Contenido editorial de Novedades (534 KB) | 247 ms |
| Contenido editorial de Radio (452 KB) | 85 ms |
| Listas de éxitos | 154 ms |
| Funciona con firma local (sin cuenta de desarrollador) | Sí |

Segundo prototipo en `../spikes/phase0/main.swift`: el motor ligero, una página propia que solo carga MusicKit JS, sin la web de Apple.

| Comprobación | Web completa de Apple | Motor ligero |
| --- | --- | --- |
| Motor listo | 1,3 s | 0,46 s |
| Memoria del proceso web | 250 MB | 19 MB |
| Memoria total en reposo (app + procesos de WebKit) | 303 MB | 84 MB |

El token público se obtiene en 0,3 s y caduca a los 45 días, así que se guarda en disco y se renueva en segundo plano.

Tu Mac: M1 Pro, 32 GB, macOS 27.3, Xcode 27.3, Swift 6.4. Sin identidades de firma ni cuenta de desarrollador configurada.

### Resultados de la fase 0 (29-12-2026, con sesión iniciada)

Registro completo en `../spikes/phase0/result.log`.

**Confirmado**

| Comprobación | Resultado |
| --- | --- |
| Inicio de sesión en la ventana de Apple | Funciona; la sesión se conserva entre arranques |
| Canción completa con la suscripción, 256 kbps | Funciona (226 s de duración, no la muestra de 30 s) |
| API con `URLSession` nativo y tu sesión | Funciona en todos los endpoints probados |
| Biblioteca | Unas 3.000 canciones, 800 álbumes y varias decenas de playlists |
| Emisora personal | Funciona |
| Letras por línea y por palabra | Las dos disponibles, unos 270 ms cada una |
| Pausa / reanudar | 1 ms / 45 ms |
| Salto dentro de la canción | 400 ms |
| Memoria total reproduciendo | 118–120 MB, estable tras 5 canciones |

**Problemas encontrados**

| Problema | Medido | Objetivo |
| --- | --- | --- |
| Primera canción tras abrir la app | 3,1 s hasta que suena | < 0,5 s |
| Cambiar a otra canción | 1,7 s | < 0,5 s |
| Canción ya preparada en la cola | 1,1 s | < 0,5 s |
| Siguiente pista del álbum, pulsando «siguiente» | 0,7 s | < 0,5 s |
| Radio en directo (Apple Music 1) | No arranca y no da error | Que suene |
| Biblioteca desde el servidor | 0,6–1,0 s por cada 25 elementos | — |

Lo que implican:

- **Latencia al reproducir.** No está investigado todavía en qué se va el tiempo (catálogo, licencia DRM o descarga del audio), ni cuánto tarda Music.app o la web de Apple en lo mismo. Hasta saberlo, el objetivo de 0,5 s está en riesgo. Vías a probar: calentar el motor al abrir la app, pedir la licencia por adelantado y, como último recurso, un segundo motor en espera con la canción siguiente ya cargada (reanudar tarda 45 ms), que costaría unos 35 MB más de memoria.
- **Radio en directo.** Sin resolver. Las emisoras en directo usan otro tipo de flujo que las canciones; hay que averiguar cómo las arranca la web de Apple.
- **Biblioteca lenta en el servidor.** Confirma que hay que tenerla en local: la sincronización inicial son unas 40 peticiones en paralelo y después todo es instantáneo.
- **Memoria.** El motor ocupa 63 MB reproduciendo (contenido web 35, GPU 20, red 8), más de los 45 MB previstos. Quedan 87 MB para la app.

### Fase 0, segunda ronda: latencia y radio (29-12-2026)

Banco de pruebas en `../spikes/runner/` (`run.sh <experimento>`; registros en `logs/`). Mide hasta que el audio avanza de verdad, no hasta que la llamada responde.

**En qué se va el tiempo al arrancar una canción.** Son cuatro peticiones encadenadas a Apple:

| Paso | Tiempo | Se puede evitar |
| --- | --- | --- |
| 1. Datos de la canción | 150–320 ms | Sí: pasando al motor los datos que ya tenemos (`setQueue({items:[…]})`) |
| 2. Permiso de reproducción (`webPlayback`) | 230–500 ms | No; solo adelantarlo |
| 3. Abrir el audio | 60–200 ms | No |
| 4. Licencia del DRM | 250–530 ms | No; solo adelantarla |

La primera canción tras abrir la app añade una comprobación de cuenta de 0,4–0,55 s.

**Mediciones**

| Caso | Tiempo hasta que suena |
| --- | --- |
| Canción por identificador, como en la primera ronda | 1,27–1,46 s |
| Canción pasando los datos completos | **0,84 s** |
| Primera canción tras abrir la app | 1,8–2,0 s |
| «Siguiente» en un álbum | 0,72 s |
| Fin natural de una pista a la siguiente | **0,68 s de silencio** (no es continuo) |
| Cambio a una canción ya preparada en un segundo reproductor | **0,35–0,41 s** |
| Radio en directo, en caliente | 0,9–2,4 s |

**Descartado tras probarlo**

- *Build del motor que usa la web de Apple:* en nuestra página no reproduce canciones y gasta el doble de memoria.
- *Ajuste oculto `mk-force-audio-mse`:* parecía dar 0,48 s, pero no pide la licencia y el audio avanza a 0,4× sin descifrar. No sirve.
- *Ajuste oculto `mk-hlsjs-song-playback`:* casi sin silencio entre pistas (74 ms), pero arranca más lento (0,97 s) y dio un error de licencia.
- *Copiar a Sidra:* por dentro es la web de Apple en Electron; no tiene lógica propia de reproducción.

**Segundo reproductor en espera.** Una segunda instancia de MusicKit dentro de la misma página (un `iframe` del mismo origen, sin proceso nuevo) prepara la siguiente canción en silencio y en pausa; al cambiar, suena en 0,35–0,41 s. Comprobado que la canción activa sigue a velocidad normal mientras la otra se prepara, una vez bloqueado el aviso `mk-player-tsid` con el que MusicKit pausa a los demás reproductores. Pendiente:

- Al preparar una canción se envían a Apple avisos de reproducción aunque no se llegue a oír (19 avisos en 4 canciones). Hay que retenerlos hasta que suene de verdad, para no ensuciar el historial ni las recomendaciones. Sin diseñar.
- Solo acelera lo previsible: la siguiente de la cola, o la que está bajo el ratón. Un clic sobre una canción cualquiera sigue en 0,84 s.
- Usarlo para cerrar el silencio entre pistas está sin probar.

**Radio en directo: causa encontrada.** Usa otro reproductor interno (hls.js), que MusicKit carga la primera vez que hace falta. Si antes han sonado canciones, ese primer intento falla con un error que MusicKit se traga («undefined is not a constructor»); el segundo intento funciona. Arreglo comprobado en 4 de 4 pruebas: reintentar una vez si a los 3 s no suena. Sin probar: cargar hls.js al arrancar el motor para que no falle ni el primero.

**Memoria, corregida.** Los 50 MB del proceso de la app en la primera ronda eran de la descarga del token en la prueba. Con el token en caché el proceso ocupa 31–35 MB.

| Situación | App | WebKit | Total |
| --- | --- | --- | --- |
| Un reproductor, en reposo | 31 | 43 | 74 MB |
| Un reproductor, sonando canciones | 35 | 63–69 | ~100 MB |
| Dos reproductores, uno sonando | 35 | 85–88 | 120–122 MB |
| Radio en directo sonando | 35 | ~108 | ~143 MB |

Todo esto es sin interfaz. Con dos reproductores quedan unos 28 MB bajo el tope de 150 para interfaz, carátulas y base de datos; con uno, unos 50 MB. Escuchando radio en directo el tope se supera casi seguro.

### Fase 0, tercera ronda: perfilado del motor (29-12-2026)

Detalle completo, flags y comparativa de motores en [docs/MOTOR.md](docs/MOTOR.md).

- **La red no es el cuello de botella.** Con 17 ms de ping, el permiso y la licencia tardan unos 240 y 300 ms: es tiempo de servidor de Apple. Van en orden obligado, así que solo se pueden adelantar.
- **El permiso se puede adelantar dentro de MusicKit** sin efectos secundarios: 0,65–0,72 s al pulsar.
- **Un reproductor propio mínimo funciona.** Pide permiso y licencia por adelantado (0,57–0,67 s en segundo plano) y al pulsar suena en 0,27–0,32 s, sin segundo motor y sin avisos de reproducción falsos.
- **Suelo de 0,26 s** del reproductor de audio de WebKit, presente hasta al reanudar una pausa.

| Enfoque | Hasta que suena |
| --- | --- |
| MusicKit con datos completos | 0,84–0,92 s |
| MusicKit con permiso adelantado | 0,65–0,72 s |
| Dos MusicKit | 0,35–0,41 s |
| Reproductor propio, canción preparada | 0,27–0,32 s |
| Reproductor propio, sin preparar | 0,82 s |

**Dirección propuesta:** reproductor propio para canciones, MusicKit para sesión y radio, y MusicKit completo como respaldo. Pendiente antes de construirlo: enviar nosotros los avisos de reproducción (historial y recuento para artistas) y cerrar el silencio entre pistas.

### Fase 0, cuarta ronda: MusicKit nativo sin cuenta de pago (29-12-2026)

Funciona. El token automático de la app falla, pero dándole al framework el token de la web como proveedor propio, `ApplicationMusicPlayer` reproduce canciones construidas desde nuestra API: 49–86 ms con la canción preparada, 0,77 s sin preparar, 135 MB en total (app 53 + proceso de audio del sistema 82). Comparativa con el reproductor propio en [docs/MOTOR.md](docs/MOTOR.md).

Segunda pasada, con Music.app cerrada: **funciona sin ella**. Reproduce la canción entera, pasa sola a la siguiente (parón del reloj de 332 ms como mucho), insertar una canción como siguiente es instantáneo y saltar a ella tarda 0,18 s, y la radio en directo arranca a los 2,0 s. Memoria: 96 MB (app 19 + proceso de audio 77) si no se usan las peticiones del framework. **Dirección propuesta: MusicKit nativo para canciones y radio.**

Tercera pasada: los avisos de reproducción llegan al historial (comprobado), la calidad es AAC a unos 256 kbps, igual que la web, y hay volumen propio mediante una función interna del reproductor (`setRelativeVolume:`), que funciona pero no es pública en macOS. Usar las peticiones de datos del framework sube la app de 19 a 53 MB: los datos se piden con nuestro cliente. Las pruebas de reproducción deben usar canciones del historial del usuario, porque todo lo que suena entra en él.

## 2. Decisiones de arquitectura

### Interfaz 100 % nativa, reproductor oficial del sistema

Decisión del 30-12-2026, tras la fase 0. Sustituye al diseño inicial, que usaba un `WKWebView` oculto con MusicKit JS; ese diseño queda como alternativa y está descrito en [docs/MOTOR.md](docs/MOTOR.md).

```
┌──────────────────────── Presto.app (Swift) ────────────────────────┐
│  Interfaz nativa (SwiftUI + AppKit en listas grandes)              │
│        │                         │                                 │
│  Capa de datos              Reproductor                            │
│  URLSession → API           MusicKit nativo (ApplicationMusicPlayer)│
│  SQLite (caché+biblioteca)  el audio suena en un proceso del sistema│
└────────────────────────────────────────────────────────────────────┘
```

- **Sin WebView, sin Chromium y sin Electron.** El audio y el DRM los lleva `RemotePlayerService`, un proceso de macOS de unos 77 MB.
- **Sin pantalla de inicio de sesión.** La app usa la cuenta de Apple Music que ya tiene el Mac. Pide el permiso de Apple Music del sistema una vez y obtiene de él el token de usuario.
- **Los datos no pasan por el framework.** Las peticiones a la API van por `URLSession` propio. Usar `MusicDataRequest` sube la memoria de la app de 19 a 53 MB.
- **Token de la app:** el público de la web de Apple, leído en ejecución y renovado solo. Es el punto gris del proyecto; la salida oficial es la cuenta de desarrollador de 99 $/año.
- **Volumen propio:** por `setRelativeVolume:`, una función interna del reproductor. Si Apple la retira, la app suena al volumen del sistema.
- **Firma:** un certificado autofirmado local mantiene el permiso entre compilaciones. Con firma ad hoc, macOS lo vuelve a pedir en cada compilación.

### Tecnologías

| Pieza | Elección | Motivo |
| --- | --- | --- |
| Lenguaje | Swift 6, concurrencia estricta | Nativo, sin runtime intermedio |
| Interfaz | SwiftUI; `NSTableView`/`NSCollectionView` donde SwiftUI no llegue al presupuesto | Listas de 10 000 canciones sin tirones |
| Base de datos | SQLite con GRDB, búsqueda FTS5 | Biblioteca entera en local, consultas en microsegundos |
| Imágenes | Nuke | Descarga, decodificación fuera del hilo principal, caché en disco |
| Proyecto | XcodeGen (`project.yml`) + un paquete Swift local con varios módulos | El repositorio no guarda un `.xcodeproj` ilegible |
| Sistema mínimo | macOS 26 | Decisión tuya |

Dependencias externas: solo GRDB y Nuke. Hay que instalar XcodeGen con Homebrew.

Sobre macOS 26: se compila con ese mínimo y no se usa ninguna API exclusiva de macOS 27 sin alternativa. En este Mac solo puedo ejecutar la app en macOS 27.3, así que el comportamiento real en macOS 26 queda sin verificar hasta que alguien la pruebe allí o se monte una máquina virtual.

### Por qué Swift y no Rust

Los dos compilan a código máquina y en velocidad bruta son equivalentes. El lenguaje no decide aquí; decide la interfaz.

- **Rust no tiene toolkit nativo de macOS.** Las opciones serían pintar la interfaz en un WebView (Tauri, justo lo que hace lentos a Sidra y Cider), dibujarla a mano con GPUI o egui rehaciendo controles, menús y accesibilidad, o un núcleo en Rust con interfaz en Swift y un puente entre dos lenguajes.
- **Todo lo que hace falta del sistema es API de Swift/Objective-C:** MusicKit para reproducir, teclas multimedia, Centro de control, tablas nativas.
- **La memoria no la domina el lenguaje.** Swift tampoco tiene recolector de basura. Lo que pesa son las carátulas y el proceso de audio.
- **Rust compensaría si la app fuera multiplataforma,** y eso está descartado.

## 3. De dónde sale la velocidad

El cliente oficial y los basados en Electron esperan a la red para pintar. Presto pinta primero y actualiza después.

1. **Caché en disco con revalidación en segundo plano.** Toda pantalla ya visitada se pinta desde SQLite en el primer fotograma; la respuesta nueva de la red sustituye a la vieja sin parpadeo.
2. **Biblioteca en local.** Canciones, álbumes, artistas y playlists se sincronizan a SQLite. Navegar, ordenar y buscar en la biblioteca no toca la red nunca.
3. **Precarga.** Al pasar el ratón sobre un álbum o artista se pide su página; al hacer clic ya está.
4. **Imágenes al tamaño exacto.** Se pide a Apple la carátula en los píxeles que se van a pintar, se decodifica fuera del hilo principal y, mientras llega, se muestra el color de fondo que la API ya da para cada carátula.
5. **Canción siguiente preparada.** La siguiente de la cola, o la que está bajo el ratón, se inserta y se prepara por adelantado: suena en 50–250 ms.
6. **Nada bloquea el hilo principal.** Red, JSON, base de datos e imágenes van fuera.

### Presupuestos (lo que significa «rápido», y lo que mediré)

| Métrica | Objetivo |
| --- | --- |
| Arranque en frío hasta ventana con contenido | < 400 ms |
| Cambiar de sección ya visitada | < 50 ms, sin indicador de carga |
| Abrir álbum/artista/playlist no visitado | Esqueleto inmediato, contenido < 300 ms |
| Scroll en biblioteca de 10 000 canciones | 120 fps sin fotogramas perdidos |
| Búsqueda en biblioteca | Resultado en cada pulsación |
| Búsqueda en catálogo | < 250 ms tras dejar de escribir |
| Pulsar reproducir hasta que suena | < 250 ms con la canción preparada (medido: 49–250 ms). Clic en frío: 0,77 s medidos, sin objetivo cerrado |
| Memoria en uso normal | **< 150 MB, tope duro** |

Cada métrica lleva instrumentación (`os_signpost`) desde la fase 1 y un panel de depuración para verla en vivo.

### Presupuesto de memoria

El tope de 150 MB cuenta **todo**: el proceso de Presto más `RemotePlayerService`, el proceso del sistema que reproduce el audio y que en el Monitor de Actividad sale en una fila aparte. Como referencia, Music.app ocupaba 606 MB reproduciendo en este Mac.

| Parte | Presupuesto |
| --- | --- |
| Proceso de audio del sistema | 82 MB (medido: 70–82 MB) |
| Carátulas decodificadas en memoria | 20 MB, caché con tope fijo |
| Interfaz, modelos y base de datos | 40 MB |
| Margen | 8 MB |

La app con el reproductor cargado y sin interfaz ocupa 19 MB, así que la interfaz, los modelos y la base de datos tienen unos 21 MB reales por encima de eso. Es justo.

Cómo se sostiene:

- No se usan las peticiones de datos de MusicKit, solo el reproductor.
- Las carátulas se decodifican al tamaño exacto en que se pintan y la caché en memoria tiene tope; el resto vive en disco.
- Las listas reciclan celdas: 10 000 canciones no son 10 000 vistas.
- El JSON de la API se convierte a modelos compactos y se descarta; no se guarda en memoria.
- Ante presión de memoria del sistema se vacían las cachés.
- La memoria total se mide al final de cada fase. Si una fase supera el tope, se arregla antes de pasar a la siguiente.

## 4. Funciones

### Incluidas (paridad con el cliente oficial)

- **Buscar:** catálogo y biblioteca, sugerencias, mejores resultados, categorías.
- **Inicio:** recomendaciones personales, mezclas, escuchado recientemente, emisoras para ti.
- **Novedades:** todo el contenido editorial, con sus páginas «Ver todo».
- **Radio:** emisoras por género y artista, tu emisora personal y emisoras en directo (estas últimas, pendientes de resolver).
- **Biblioteca:** añadidos recientemente, artistas, álbumes, canciones, playlists con carpetas.
- **Páginas de detalle:** álbum, playlist, artista (top, discografía, similares), emisora, género.
- **Reproductor:** reproducir, pausar, buscar posición, anterior/siguiente, aleatorio, repetir, volumen, cola «A continuación» con reordenar y quitar, historial, reproducción automática, minirreproductor.
- **Letras:** estáticas (texto completo) y en tiempo real, sincronizadas con la música línea a línea, con la línea actual resaltada, desplazamiento automático y clic en una línea para saltar a ese punto. Si Apple da tiempos por sílaba para la canción, resaltado palabra a palabra. Panel lateral y vista a pantalla completa. Se guardan en caché para que aparezcan al instante la segunda vez.
- **Edición:** añadir y quitar de la biblioteca, crear y editar playlists, favoritos.
- **Sistema:** teclas multimedia, Centro de control, menús y atajos iguales que Music.app, menú del Dock.

### Fuera por limitación de Apple

Audio sin pérdida y Hi-Res, Dolby Atmos, AutoMix, descargas sin conexión, Apple Music Sing, SharePlay, compras en iTunes Store, sincronización con dispositivos. La calidad es AAC 256 kbps.

### Por verificar antes de prometerlas

AirPlay, vídeos musicales, emisoras personales y canciones subidas a la biblioteca con el motor nativo. La radio en directo arrancó en la fase 0, pendiente de verificar con más detalle.

El fundido entre canciones ya está en Ajustes, apagado y marcado como experimental. Se midió una vez, con el Mac en silencio; falta oírlo ([fase-8-fundido.md](docs/fases/fase-8-fundido.md)).

## 5. Fases

Cada fase acaba con algo que puedes abrir y probar.

| Fase | Contenido | Resultado | Estado a 30-12-2026 |
| --- | --- | --- | --- |
| **0. Riesgo** | Inicio de sesión, reproducir una canción completa y una emisora en directo desde el WebView oculto, peticiones nativas con tu sesión, medir latencia | Sabemos con certeza si la arquitectura vale | Hecha. El motor acabó siendo MusicKit nativo, no el WebView |
| **1. Esqueleto** | Proyecto, ventana, barra lateral, navegación, cliente de API, caché SQLite, imágenes, instrumentación | App que abre y navega con datos reales | Hecha |
| **2. Reproductor** | Motor, barra de reproducción, cola, teclas multimedia | Se puede escuchar música | Hecha. Falta oírlo con sonido más allá de una canción suelta |
| **3. Biblioteca** | Sincronización, canciones/álbumes/artistas/playlists, búsqueda local | Usable a diario para tu música | Hecha |
| **4. Catálogo** | Inicio, Novedades, Radio, páginas de detalle, búsqueda en catálogo | Paridad de navegación | Hecha |
| **5. Edición y letras** | Biblioteca, playlists, favoritos, letras estáticas y sincronizadas | Paridad funcional | Letras hechas. Edición hecha, probada contra la cuenta real el 30-12-2026 y encendida por defecto desde entonces |
| **6. Rendimiento y pulido** | Medir todos los presupuestos, corregir lo que no llegue, atajos, minirreproductor, ajustes, icono | Versión 1.0 | A medias: medido y perfilado; arranque y navegación siguen fuera de presupuesto. Sin minirreproductor, ajustes ni icono |
| **7. Open source** | README, licencia, compilación automática en GitHub, primera versión publicada | Repositorio público, cuando tú lo digas | Sin empezar |

El repositorio de GitHub es **privado** hasta que decidas abrirlo.

### Reparto del trabajo

Las piezas independientes (cliente de API, base de datos, pantallas) se reparten en paralelo entre agentes Opus con esfuerzo alto. La integración, la revisión y las mediciones se hacen en la sesión principal.

**Si la fase 0 falla:** el plan B es un motor Chromium con Widevine en lugar de WebKit. Es bastante peor (app de 200 MB, y Widevine exige una firma de Google que no es trivial de conseguir), así que solo se consideraría con la prueba en la mano.

### Cómo se verifica

- Tests unitarios del cliente de API contra respuestas reales grabadas.
- Tests del puente con el motor.
- En cada fase compilo, abro la app y la reviso yo mismo con capturas antes de decirte que está.
- Los presupuestos se miden con datos, no a ojo.

## 6. Estructura

```
~/dev/apple-music/
├── spikes/            copia de trabajo de los prototipos, con registros
├── signing/           llavero y certificado de firma local (fuera del repositorio)
└── presto/            repositorio git
    ├── project.yml
    ├── App/           ventana, menús, escenas
    ├── Packages/
    ├── Packages/PrestoKit/      un paquete Swift, un módulo por carpeta
    │   ├── Sources/MusicAPI/    cliente, modelos, token de la app
    │   ├── Sources/Store/       SQLite: caché y biblioteca
    │   ├── Sources/Engine/      permiso, token de usuario y reproductor nativo
    │   ├── Sources/PrestoUI/    pantallas y componentes, sin depender de la API
    │   ├── Sources/AppCore/     une API, caché e interfaz; métricas
    │   └── Tests/
    └── spikes/                  prototipos de la fase 0
```

## 7. Licencia y lo que condiciona Apple

- **Licencia: MIT.** Es la permisiva estándar: cualquiera puede usar, modificar, redistribuir y vender el código con solo conservar el aviso de copyright.
- **Apple no condiciona la licencia** porque el repositorio no contiene código suyo. MusicKit es un framework del sistema.
- **No se toca el DRM.** El audio lo descifra el reproductor del sistema. No se extrae ni se guarda nada.
- **Marcas:** ni «Apple Music» en el nombre ni su logotipo. El README dirá que no está afiliado a Apple.
- **El punto gris:** sin cuenta de pago, la app usa en ejecución el mismo token público que usa la web music.apple.com. Es lo que hacen Cider y Sidra. Apple no lo respalda oficialmente y podría romperlo con un cambio en su web. La alternativa oficial cuesta 99 $/año.
- **Tu contraseña:** la app no tiene inicio de sesión propio; usa la cuenta de Apple Music ya configurada en el Mac. Nunca ve tu contraseña.
- **Firma:** las compilaciones van con firma local. Para ti funciona sin más. Quien se la descargue tendrá que autorizarla a mano la primera vez, porque notarizarla exige la cuenta de pago.

## 8. Decisiones tomadas

- Nombre: **Presto**. Identificador de la app: `app.presto.Presto`.
- Lenguaje: Swift.
- Sistema mínimo: macOS 26.
- Memoria: tope duro de 150 MB.
- Letras estáticas y sincronizadas dentro del alcance.
- GitHub privado por ahora.
- Token público de la web de Apple; la vía oficial de pago queda como opción futura.
- Motor de reproducción: MusicKit nativo (30-12-2026).
- Git: commits pequeños y una rama por fase, que no se borra.
