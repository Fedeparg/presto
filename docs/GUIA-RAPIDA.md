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

`Scripts/build.sh` firma con el certificado local «Presto Local Development» si existe `Scripts/local-signing.env` (no está en git: hay que copiarlo a cada copia de trabajo nueva).

## Pruebas

```bash
cd Packages/PrestoKit && swift test
```

La interfaz con datos de mentira, con su prueba automática (clics y teclas simulados, mide scroll, repintados y memoria):

```bash
cd Packages/PrestoKit && PRESTO_SELFTEST=1 swift run -c release UIPreview
```

Sin `PRESTO_SELFTEST` abre la misma interfaz para mirarla a mano, sin tocar la cuenta.

## Medir

| Qué | Cómo |
| --- | --- |
| Arranque, navegación y memoria de la app real | `Scripts/measure.sh "qué ha cambiado"` (añade una fila a [MEDICIONES.md](MEDICIONES.md)) |
| Lo mismo sin apuntarlo | `PRESTO_MEASURE_DRY=1 Scripts/measure.sh` |
| Clic → suena, pausa, memoria sonando | `Scripts/playback-check.sh` (reproduce 4 s la última canción del historial; exige el Mac silenciado) |
| Clic → suena con la canción preparada | `Scripts/playback-check.sh --prepared` |
| La letra real de la canción que suena (tipo y tiempos, no el texto) | `Scripts/playback-check.sh --lyrics` |
| La edición contra la cuenta real (**escribe en la cuenta** y lo deshace; `--ensayo` solo lee) | `Scripts/edit-check.sh --contra-mi-cuenta` |
| En qué funciones se va el tiempo | añadir `--env PRESTO_PROFILE=/ruta/informe.txt` a una medición |
| Navegación entre secciones, muchas vueltas | `PRESTO_SELFTEST=1 PRESTO_SELFTEST_ONLY=nav swift run -c release UIPreview` |

## Variables de entorno de la app

Se pasan con `open -n Presto.app --env NOMBRE=valor`.

| Variable | Para qué |
| --- | --- |
| `PRESTO_DATA_DIR=/carpeta` | Usa otra carpeta de datos, sin tocar la de verdad |
| `PRESTO_SNAPSHOT=/ruta.png` | Guarda una captura de la ventana y sale |
| `PRESTO_ROUTE=library-albums` | Pantalla con la que se abre (`home`, `search`, `album:123`, `artist:123`…) |
| `PRESTO_DEBUG_PANEL=1` | Abre con el panel de rendimiento (también ⇧⌘D) |
| `PRESTO_MEASURE=/ruta.json` | Recorre la app, mide y sale |
| `PRESTO_PLAYBACK_CHECK=/ruta.json` | Reproduce la última canción del historial, mide y sale |
| `PRESTO_PLAYBACK_LYRICS=only` | Con la anterior: pide la letra de las cinco últimas canciones del historial sin reproducir nada |
| `PRESTO_PROFILE=/ruta.txt` | Muestreador del hilo principal |
| `PRESTO_ANIMATED_ARTWORK=0` | Apaga las carátulas animadas. Encendidas por defecto |
| `PRESTO_MOTION_BRAKE=rate` | Cómo se paran las carátulas animadas al pasar a otra app: `rate` (frenan, por defecto), `fade` (fundido con la fija) o `cut` (en seco) |
| `PRESTO_MOTION_CHECK=/ruta.json` | Con `PRESTO_ROUTE`: mide las carátulas animadas de esa página, guarda dos capturas y sale |
| `PRESTO_MOTION_MAXIMUM=8` | Otro tope de carátulas animadas a la vez, para medir. Por defecto, 72 |
| `PRESTO_MOTION_PLAY=1` | Con la anterior: reproduce mientras mide la canción más reciente del historial. Solo con el Mac silenciado |
| `PRESTO_MOTION_SWITCH=1` | Con `PRESTO_MOTION_CHECK`: en vez de medir, pasa al Finder y vuelve con cada modo de frenado, minimiza y oculta, y guarda las capturas. Pone ventanas delante |
| `PRESTO_MOTION_WAIT=60` | Con `PRESTO_MOTION_CHECK`: espera esos segundos antes de medir, para poner una canción a mano |
| `PRESTO_MOTION_SAMPLES=60` | Con `PRESTO_MOTION_CHECK`: cuántas muestras toma, una cada cinco segundos (seis si no se dice) |
| `PRESTO_ALLOW_LIBRARY_WRITES=1` | **Activa la edición de la biblioteca.** Apagada por defecto. Probada contra la cuenta el 30-12-2026 |
| `PRESTO_EDIT_CHECK=/ruta.json` | Prueba de la edición contra la cuenta; mejor con `Scripts/edit-check.sh` |

## Ramas

Ninguna está borrada ni subida a GitHub. `main` es la suma de todas las fases, unidas con commits de fusión para que se vea de dónde viene cada cosa.

| Rama | Qué hay |
| --- | --- |
| `fase-0-riesgo` | Las pruebas de viabilidad |
| `fase-1-esqueleto` | Ventana, navegación, cliente de la API, caché, carátulas, medidas |
| `fase-2-reproductor` | Motor, barra, cola, teclas multimedia |
| `fase-3-biblioteca` | Biblioteca en SQLite y su sincronización |
| `fase-4-catalogo` | Novedades, Radio, artista, búsqueda |
| `fase-5-letras` | Letras y edición de la biblioteca |
| `fase-6-rendimiento` | Preparar con el ratón encima, avisos de memoria, muestreador |
| `experimento/fase-6-paginas-vivas` | Experimento descartado, con sus cifras |
| `trabajo/…` | El trabajo de cada agente antes de fusionarlo en su fase |

Para ver qué aportó una fase: `git log --oneline --first-parent main` y, de cada fusión, `git log <fusión>^1..<fusión>^2`.

Para deshacer una fase entera: `git revert -m 1 <commit de fusión>`.
