# Guía rápida

Cómo compilar, abrir, probar y medir Presto, y dónde está cada cosa. El porqué de cada decisión está en los diarios de [fases/](fases/README.md).

## Compilar y abrir

```bash
Scripts/build.sh Release
```

Imprime en la última línea la ruta de la app. Ábrela siempre con `open`, nunca ejecutando el binario: firmada de otra forma, el sistema vuelve a pedir el permiso de Apple Music.

```bash
open build/Build/Products/Release/Presto.app
```

`Scripts/build.sh` firma con el certificado local «Presto Local Development» si existe `Scripts/local-signing.env` (no está en git). Cómo crearlo, en [COMPILAR.md](COMPILAR.md).

## Pruebas

```bash
cd Packages/PrestoKit && swift test
```

La interfaz con datos de mentira, con su prueba automática (clics y teclas simulados, mide scroll, repintados y memoria):

```bash
cd Packages/PrestoKit && PRESTO_SELFTEST=1 swift run -c release UIPreview
```

Sin `PRESTO_SELFTEST` abre la misma interfaz para mirarla a mano, sin tocar la cuenta.

El autotest y las capturas de UIPreview se ejecutan **en segundo plano**: la ventana se aparca en la esquina inferior izquierda (solo asoma una esquina) y no te quita el foco. Así no prueba los atajos de teclado ni los clics reales en la barra lateral (usa un camino alternativo); con `PRESTO_SELFTEST_FRONT=1` se pone delante y los prueba, pero solo si se abre como `.app` con `open`: el ejecutable suelto se queda detrás y se los salta.

Si tienes una app a pantalla completa, la ventana aparece igualmente en el espacio que estás viendo. Si no lo consigue, el autotest acaba enseguida con código 2 y un solo mensaje: sal de la pantalla completa y repítelo.

Para lanzar dos copias a la vez, dale a cada ejecutable un nombre distinto. Las preferencias van con el nombre, y si coinciden se estorban. El autotest no empieza si ya hay otro con el mismo.

## Medir

| Qué | Cómo |
| --- | --- |
| Arranque, navegación y memoria de la app real | `Scripts/measure.sh --con-mi-cuenta "qué ha cambiado"` (añade una fila a [MEDICIONES.md](MEDICIONES.md)) |
| Lo mismo sin apuntarlo | `PRESTO_MEASURE_DRY=1 Scripts/measure.sh --con-mi-cuenta` |
| Clic → suena, pausa, memoria sonando | `Scripts/playback-check.sh --con-mi-cuenta` (reproduce 4 s la última canción del historial; exige el Mac silenciado) |
| Un videoclip en la app real: avance, calidad y memoria (cuenta como un dispositivo sonando) | `Scripts/video-check.sh --con-mi-cuenta` |
| La ventana de vídeo con un vídeo de mentira | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=video swift run -c release UIPreview` |
| Clic → suena con la canción preparada | `Scripts/playback-check.sh --con-mi-cuenta --prepared` |
| La letra real de la canción que suena (tipo y tiempos, no el texto) | `Scripts/playback-check.sh --con-mi-cuenta --lyrics` |
| Una cola entera: avanzar sola, fundido, saltos cerca del final, vídeo y vuelta, y si la ventana se queda parada | `Scripts/queue-check.sh --con-mi-cuenta "play:0,wait:3,tail:15,changes:25"` (los pasos, en `QueueCheck.swift`; con fundido, `PRESTO_CROSSFADE=6` delante) |
| Los saltos y las pausas que se cruzan, con BIEN o MAL en cada caso | `Scripts/queue-check.sh --con-mi-cuenta saltos` |
| La edición contra la cuenta real (**escribe en la cuenta** y lo deshace; `--ensayo` solo lee; `--con-huella` prueba también lo que no se puede dejar exactamente igual) | `Scripts/edit-check.sh --contra-mi-cuenta` |
| Presto frente a Música, desde fuera y con el mismo método | `Scripts/bench/compare.sh --ayuda`. Método y resultados en [COMPARATIVA.md](COMPARATIVA.md) |
| En qué funciones se va el tiempo | añadir `--env PRESTO_PROFILE=/ruta/informe.txt` a una medición |
| Lo que gasta delante y en reposo, y que no se repinte nada alrededor | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=reposo swift run -c release UIPreview`, con la pantalla encendida ([detalle](fases/fase-8-dieta-reposo.md)) |
| Si desplazarse y abrir álbumes va al ritmo de la pantalla | `Scripts/fluidez.sh --delante --corto` (minuto y medio sin tocar el Mac; sin `--delante`, aparcada detrás: no ve lo que hace el ratón). Método y cifras en [fase-10-fluidez.md](fases/fase-10-fluidez.md) |
| Navegación entre secciones, muchas vueltas | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=nav swift run -c release UIPreview` |
| Arrastrar y los menús de la barra lateral, sin que salga nada en la pantalla | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=drag swift run -c release UIPreview` ([detalle](fases/fase-9-barra.md)) |
| Artistas de la biblioteca a dos columnas: clic, teclado y volver donde se estaba | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=artists swift run -c release UIPreview` |
| La barra de herramientas, y ordenar y buscar entre 3.000 canciones | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=lists swift run -c release UIPreview` |
| El tamaño del texto al 100, 150 y 200 % | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=text swift run -c release UIPreview`. Para abrir con un tamaño sin guardarlo: `-textSizePercent 150` |
| El minirreproductor | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=mini swift run UIPreview`. Capturas: `PRESTO_MINI=1` con `PRESTO_SNAPSHOT` |
| «Ahora suena» sube y baja sin saltos, en capturas seguidas | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=now-playing swift run -c release UIPreview` ([detalle](fases/fase-10-ahora-suena.md)) |
| Arrastrar a la cola, sin mover el ratón | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=queue-drag swift run -c release UIPreview` |
| Que al abrir y cerrar un panel no se vea antes cómo va a quedar, mirando lo que pinta el sistema | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=panel-jump swift run -c release UIPreview`, con la pantalla encendida |
| Que pasar de canción no deje la ventana esperando al servidor de ventanas | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=drag-region swift run -c release UIPreview` ([detalle](fases/fase-10-paron.md)) |
| La letra a pantalla completa, con traducción | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=lyrics-full swift run -c release UIPreview`; con el panel y el relleno, `lyrics`. Capturas: `PRESTO_PLAYER_PANEL=lyrics-full PRESTO_LYRICS=foreign` con `PRESTO_SNAPSHOT`, y `-lyrics.translation YES` para encender la traducción |
| Los Ajustes | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=settings swift run -c release UIPreview`. Capturas: `PRESTO_SETTINGS=1` con `PRESTO_SNAPSHOT`; los conciertos, con `PRESTO_SETTINGS_BOTTOM=1` y `PRESTO_CONCERTS=ubicacion` (o `negada`, `sin-preguntar`, `buscando`, `vacia`; y sin ciudad escrita, `sitio`, `sitio-largo`, `sin-nombre`, `buscando-nombre`); con `esperando`, Inicio enseña el hueco de la fila mientras llega |
| Las capturas del README, sin red ni cuenta y con carátulas dibujadas | `Scripts/screenshots.sh` (`en` o `es` para un solo idioma, y detrás el nombre de una pantalla para repetir solo esa) |
| UIPreview con el catálogo inventado de las capturas, para mirarlo a mano | `PRESTO_PREVIEW_ARTWORK=generated swift run UIPreview` |
| El zip de una versión, sin publicarlo | `Scripts/release.sh 0.1.0` |

## Variables de entorno de la app

Solo existen en la variante de desarrollo (`Scripts/build.sh Release`); la que se publica no las tiene ([por qué](fases/fase-7-seguridad-binario.md)).

Se pasan con `open -g -n Presto.app --env NOMBRE=valor`. La `-g` abre la app detrás de lo que estés usando, sin quitarte el foco; quítala si quieres verla delante.

| Variable | Para qué |
| --- | --- |
| `PRESTO_DATA_DIR=/carpeta` | Usa otra carpeta de datos, sin tocar la de verdad |
| `PRESTO_SNAPSHOT=/ruta.png` | Guarda una captura de la ventana y sale |
| `PRESTO_CONCERTS_ZONE=gcpv` | Los conciertos de esa zona (un geohash de cuatro caracteres), sin tocar los ajustes ni pedir la ubicación |
| `PRESTO_ROUTE=library-albums` | Pantalla con la que se abre (`home`, `search`, `album:123`, `artist:123`…) |
| `PRESTO_DEBUG_PANEL=1` | Abre también la ventana del panel de rendimiento y pone su botón arriba a la derecha. Sin ella, el botón no sale: el panel se abre con ⇧⌘D |
| `PRESTO_MEASURE=/ruta.json` | Recorre la app, mide y sale |
| `PRESTO_PLAYBACK_CHECK=/ruta.json` | Reproduce la última canción del historial, mide y sale |
| `PRESTO_PLAYBACK_LYRICS=only` | Con la anterior: pide la letra de las cinco últimas canciones del historial sin reproducir nada |
| `PRESTO_LYRICS_IDS=123,456` | Con la anterior: las letras de esas canciones del catálogo |
| `PRESTO_QUEUE_CHECK=/ruta.json` | Recorre una cola con los pasos de `PRESTO_QUEUE_STEPS` y sale; mejor con `Scripts/queue-check.sh`. `PRESTO_QUEUE_SONGS`, cuántas canciones; `PRESTO_QUEUE_LIBRARY=1`, las de la biblioteca si están; `PRESTO_QUEUE_PERIOD`, cada cuántos milisegundos mira; `PRESTO_QUEUE_STALL`, desde cuántos milisegundos cuenta un parón; `PRESTO_QUEUE_THREADS=/ruta.txt`, qué hacía cada hilo de la app en cada parón de la ventana; `PRESTO_PLAY_WAITS=1`, la orden de sonar espera a que cargue la canción, para comparar |
| `PRESTO_NEW_QUEUES=1` | Un clic con música sonando pone otra cola, en vez de meter la canción en la que hay. Para comparar |
| `PRESTO_VIDEO_CHECK=/ruta.json` | Abre un videoclip sin sonido, mide y sale; mejor con `Scripts/video-check.sh`. `PRESTO_VIDEO_ID` elige cuál |
| `PRESTO_PROFILE=/ruta.txt` | Muestreador del hilo principal |
| `PRESTO_NETWORK_LOG=/ruta.jsonl` | Una línea por petición, con sus fases, entre las medidas de la app. Sin parámetros ni identificadores |
| `PRESTO_ANIMATED_ARTWORK=0` | Apaga las carátulas animadas. Encendidas por defecto |
| `PRESTO_MOTION_BRAKE=rate` | Cómo se paran las carátulas animadas al pasar a otra app: `rate` (frenan, por defecto), `fade` (fundido con la fija) o `cut` (en seco) |
| `PRESTO_MOTION_CHECK=/ruta.json` | Con `PRESTO_ROUTE`: mide las carátulas animadas de esa página, guarda dos capturas y sale |
| `PRESTO_MOTION_MAXIMUM=8` | Otro tope de carátulas animadas a la vez, para medir. Por defecto, 72 |
| `PRESTO_MOTION_PLAY=1` | Con `PRESTO_MOTION_CHECK`: reproduce mientras mide la canción más reciente del historial. Solo con el Mac silenciado |
| `PRESTO_MOTION_SWITCH=1` | Con `PRESTO_MOTION_CHECK`: en vez de medir, pasa al Finder y vuelve con cada modo de frenado, minimiza y oculta, y guarda las capturas. Pone ventanas delante |
| `PRESTO_MOTION_WAIT=60` | Con `PRESTO_MOTION_CHECK`: espera esos segundos antes de medir, para poner una canción a mano |
| `PRESTO_MOTION_SAMPLES=60` | Con `PRESTO_MOTION_CHECK`: cuántas muestras toma, una cada cinco segundos (seis si no se dice) |
| `PRESTO_ALLOW_LIBRARY_WRITES=0` | **Apaga la edición de la biblioteca**, que viene encendida desde el 30-12-2026. En capturas, mediciones y pruebas automáticas viene apagada y solo la enciende `=1` |
| `PRESTO_EDIT_CHECK=/ruta.json` | Prueba de la edición contra la cuenta; mejor con `Scripts/edit-check.sh` |
| `PRESTO_API_PROBE=/ruta.json` | Prueba con la cuenta llamadas de la API que la app aún no usa; mejor con `Scripts/api-probe.sh`. Lo aprendido, en `API-SIN-DOCUMENTAR.md` |

## Ramas

Cada fase se hizo en su rama. `main` es la suma de todas las fases, unidas con commits de fusión para que se vea de dónde viene cada cosa.

| Rama | Qué hay |
| --- | --- |
| `fase-0-riesgo` | Las pruebas de viabilidad |
| `fase-1-esqueleto` | Ventana, navegación, cliente de la API, caché, carátulas, medidas |
| `fase-2-reproductor` | Motor, barra, cola, teclas multimedia |
| `fase-3-biblioteca` | Biblioteca en SQLite y su sincronización |
| `fase-4-catalogo` | Novedades, Radio, artista, búsqueda |
| `fase-5-letras` | Letras y edición de la biblioteca |
| `fase-6-rendimiento` | Preparar con el ratón encima, avisos de memoria, muestreador |
| `fase-7-publicacion` | README, licencia, avisos y guiones para publicar |
| `fase-8-interfaz` | Rediseño de la interfaz, icono e investigación de las descargas |
| `trabajo/fase-9-integracion-final` | Las piezas de la fase 9, juntas |
| `trabajo/fase-9-publicacion` | La documentación de la 0.1 sobre ese código |
| `experimento/fase-6-paginas-vivas` | Experimento descartado, con sus cifras |
| `trabajo/…` | Cada pieza antes de fusionarse en su fase. La lista, en el [diario por fases](fases/README.md) |

Para ver qué aportó una fase: `git log --oneline --first-parent main` y, de cada fusión, `git log <fusión>^1..<fusión>^2`.

Para deshacer una fase entera: `git revert -m 1 <commit de fusión>`.
