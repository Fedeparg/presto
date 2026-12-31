# Fase 7 · Seguridad del binario que se publica

30-12-2026. Sale de la revisión de seguridad hecha antes de publicar la 0.1. El fallo grave: la app de Release llevaba dentro los modos de prueba y obedecía variables `PRESTO_*`, así que **cualquier proceso del Mac** podía abrirla y, con el permiso de Apple Music que el usuario dio a Presto, escribir y borrar en su biblioteca.

## Dos compilaciones

| | Desarrollo | Publicación |
| --- | --- | --- |
| Cómo | `Scripts/build.sh [Debug\|Release]`, `swift build`, `swift test` | `Scripts/build.sh Release --publica` |
| Sale en | `build/Build/Products/…` | `build/publica/Build/Products/Release/Presto.app` |
| Modos de prueba y de medida | sí | no existen |
| Edición de la biblioteca | ajuste, variable y modos automáticos | solo el ajuste del usuario |
| Runtime reforzado | no | sí |
| `get-task-allow` | sí, si no hay certificado local | no, ni ningún otro permiso (entitlement) |
| Rutas de quien compila (tabla de depuración) | sí | no: `strip -S` antes de firmar |

La condición es `PRESTO_PUBLICA` y va **al revés** de lo que se suele: el código de pruebas está dentro de `#if !PRESTO_PUBLICA`. Los ajustes de `project.yml` no llegan a los targets del paquete, solo los de la línea de órdenes de `xcodebuild`, y por la línea de órdenes se puede añadir una condición pero no quitar una puesta en `Package.swift`. Con una condición positiva, el autotest (`swift run -c release UIPreview`) se quedaría sin capturas ni recuentos si alguien olvidara añadirla.

**Lo que eso no cubre:** una Release hecha por otro camino (Xcode, `xcodebuild` a mano, `Scripts/build.sh Release` a secas) lleva los modos de prueba. Lo que se reparte tiene que salir de `--publica`, que al terminar ejecuta `Scripts/comprueba-publicacion.sh` y falla si queda algo: variables, una ruta de `/Users/` en cualquier archivo de la app, cualquier permiso especial (los hay que dejan inyectar código aunque el runtime reforzado esté puesto), la firma rota o el runtime sin poner.

**Lo que se sube es el zip de `Scripts/release.sh`, no la app que deja `build.sh`**: a esa le faltan las licencias y, si hay certificado local, va firmada con él, que fuera de este Mac no vale. Por eso el guion dice «Comprobada» y no «Lista para repartir».

**Ojo:** `make build` y `make run`, que es como el README de `fase-7-publicacion` manda compilar desde el código, llaman hoy a `Scripts/build.sh Release`, así que dan la variante de desarrollo, con el fallo grave dentro. Hay que cambiarlo al fusionar (ver «Al fusionar»).

Las pruebas pasan en las dos:

```bash
cd Packages/PrestoKit
swift test
swift test -Xswiftc -DPRESTO_PUBLICA --scratch-path .build-publica
```

`PublicationTests.swift` recorre el código en las dos variantes y falla si aparece un `"PRESTO_…"` fuera de la condición (también si llega al fusionar otra rama); en publicación comprueba además que un entorno con todas las variables a la vez no cambia nada. `DistributionScriptTests.swift` ejecuta `build.sh` con herramientas de mentira y, si hay `Makefile` o `release.sh`, falla si compilan, abren o firman algo que no se puede repartir. En el mismo archivo, `PublicationCheckTests` ejecuta `comprueba-publicacion.sh` de verdad sobre apps mínimas compiladas y firmadas en la prueba, cada una con un solo defecto, y mira que la rechace por ese.

## Inventario de variables

Todas las que lee el código de la app (sin contar `UIPreview` ni `EngineProbe`, que no se reparten). «Antes», en la app de Release; «después», en la de publicación. En la de desarrollo siguen igual.

| Variable | Qué permitía a quien abriera la app | Después |
| --- | --- | --- |
| `PRESTO_EDIT_CHECK` | **Escribir y borrar en la biblioteca de la cuenta**; informe en la ruta que diga | No existe |
| `PRESTO_EDIT_CHECK_RESUME` | Con la anterior, borrar lo que diga un archivo de estado escrito por otro | No existe |
| `PRESTO_EDIT_CHECK_DRY`, `_REPAIR` | Solo leer; borrar álbumes vacíos | No existen |
| `PRESTO_ALLOW_LIBRARY_WRITES` | Encender la edición que el usuario había apagado, o apagarla | No existe: decide el ajuste |
| `PRESTO_PLAYBACK_CHECK`, `_PREPARE`, `_LYRICS`, `PRESTO_LYRICS_IDS` | Reproducir música; escribir un JSON donde diga | No existen |
| `PRESTO_VIDEO_CHECK`, `PRESTO_VIDEO_ID` | Abrir un videoclip; escribir un JSON | No existen |
| `PRESTO_MOTION_CHECK`, `_PLAY`, `_SAMPLES`, `_SWITCH`, `_WAIT` | Reproducir, capturar la ventana, sobrescribir archivos, pasar al Finder y minimizar | No existen |
| `PRESTO_MEASURE` | Manejar la app sola y sobrescribir un archivo | No existe |
| `PRESTO_PROFILE`, `PRESTO_PROFILE_METRICS` | Muestrear el hilo principal y sobrescribir archivos | No existen |
| `PRESTO_SNAPSHOT`, `_PHASE`, `_SIZE`, `PRESTO_APPEARANCE`, `PRESTO_PLAYER_PANEL` | **Capturar la ventana, con la biblioteca, sin permiso de grabación de pantalla** | No existen |
| `PRESTO_DATA_DIR` | Llevar la base de datos y el token de la app a otra carpeta | No existe la variable (ver «Lo que queda fuera») |
| `PRESTO_ROUTE`, `PRESTO_DEBUG_PANEL` | Elegir la pantalla; enseñar el botón del panel | No existen |
| `PRESTO_ANIMATED_ARTWORK`, `PRESTO_MOTION_BRAKE`, `PRESTO_MOTION_MAXIMUM`, `PRESTO_FLAT_GLASS` | Ajustes de aspecto | No existen |
| `PRESTO_BODY_COUNT`, `PRESTO_SELFTEST` | Contar repintados; apagar la edición | No existen |

`MallocSpaceEfficient` (la pone la propia app al arrancar, ver `CompactMalloc`) no es un modo de prueba y sigue.

## Evidencia sobre el binario

Las dos compiladas con `Scripts/build.sh` desde el mismo código (`7bcdbd6`), el 30-12-2026 (arm64). La columna de publicación está repetida el 31-12-2026 con el guion que quita la tabla de depuración (`5693d89`) en las filas de rutas, firma y tamaño, en los símbolos de los modos de prueba y en todo lo que mira la comprobación:

| | Desarrollo | Publicación |
| --- | --- | --- |
| `strings -a` \| `grep -o 'PRESTO_[A-Z_]*'`, nombres distintos | 30 (entre ellos `PRESTO_EDIT_CHECK`, `PRESTO_SNAPSHOT`, `PRESTO_MEASURE`) | **0** |
| Nombres cortos montados en registros | 8 | **0** |
| Símbolos de `Measure/` (`nm`) | 3466 | **0** |
| Muestreador y captura | el código entero | solo las funciones públicas vacías (`run`, `png`, `quickImage`, `startIfRequested`, `writeReport`), que otros programas del paquete nombran |
| Firma (`codesign -dv`) | sin `runtime`, `flags=0x0(none)` | `flags=0x10000(runtime)` |
| Vaciado de los argumentos al arrancar (`NSArgumentDomain` en `nm`) | no | sí |
| `get-task-allow` | no (aquí hay certificado local) | no; ningún permiso |
| Rutas de la carpeta personal en el ejecutable | sí | **0** (873 antes de quitar la tabla) |
| Tamaño del ejecutable | 21,2 MB | 17,1 MB (19,6 antes) |

`strings` **no basta**: Swift no guarda como texto las cadenas de 15 bytes o menos (`PRESTO_ROUTE`, `PRESTO_PROFILE`, `PRESTO_MEASURE`, `PRESTO_SNAPSHOT`, `PRESTO_SELFTEST`…), las monta en registros con instrucciones `mov`/`movk`. El guion de comprobación busca además ese patrón en el desensamblado, y en la compilación de desarrollo lo encuentra. (Quitar código con `DEAD_CODE_STRIPPING=YES` se probó y no sirve aquí: por eso va todo con la condición.)

Sobre una copia de la app de publicación, con la firma ad hoc que hace hoy `release.sh` (sin `--options runtime`) la comprobación falla, «no tiene el runtime reforzado»; con la línea propuesta abajo pasa (`flags=0x10002(adhoc,runtime)`).

## Otros endurecimientos

- **Redirecciones** (`MusicAPI/RedirectGuard.swift`). Al cambiar de servidor URLSession quita `Authorization` pero deja `Music-User-Token`. Ahora solo se sigue una redirección al mismo origen o, por `https`, a `apple.com` y sus subdominios; las demás acaban como error 3xx. Probado con dos servidores en 127.0.0.1.
- **Vista web de vídeos.** El marco principal solo admite la carga que pide el motor; lo demás se cancela (guion, formulario, enlace) y se apunta como `video.navigationBlocked`. Si aun así se confirmara otra navegación, la página deja de estar lista y se recarga la nuestra antes de entregar ningún token. Los avisos solo valen si vienen del marco principal y del origen de la página. Los marcos interiores siguen navegando: MusicKit puede usarlos.
- **Cerrar la sesión.** La emisora personal y la letra van en rutas `/v1/catalog/` pero se piden con el token del usuario: ahora se guardan bajo `/v1/me/~…`, que es lo que se borra (y lo que impide que una respuesta tardía de la cuenta anterior se guarde). También se borra lo que las versiones anteriores guardaron con la clave de catálogo, la emisora y la letra; como la caché solo borra por prefijo, con la letra se van las fichas sueltas de canciones (`/v1/catalog/<tienda>/songs/`), de la tienda actual. La letra se guarda ya con «ticket», como lo demás. (La relación de un elemento del catálogo con la biblioteca también lleva el token del usuario, pero solo se pide al editar y no se guarda.) Consecuencia: al cambiar de cuenta se vuelven a descargar las letras. En las cuentas sin emisora, cuyo dueño se duda en cada arranque, **la letra se queda**, como las imágenes: es igual para todas las cuentas, y borrarla dejaría sin ella a quien se quede sin conexión. En esa duda tampoco se borran las fichas de canciones ni las letras con la clave antigua, que ya no se leen y se van cuando la caché llega a su tope. Si el token cambia con la app abierta, sí se borra todo.
- **Ajustes de encendido y apagado** (`SwitchSetting`). Un valor que no fuera booleano se leía como encendido: `defaults write app.presto.Presto library.editing NO`, sin `-bool`, guarda un texto y dejaba la edición permitida. Ahora «NO» es que no, y lo que no se entiende cuenta como apagado.
- **Runtime reforzado y sin `get-task-allow`** en la de publicación. Con firma ad hoc Xcode desactiva el runtime reforzado aunque se le pida, así que `build.sh` vuelve a firmar con `--options runtime`.

## Sin probar: pasarlo en la app real

No se ha abierto Presto ni tocado ninguna cuenta. Tampoco se ha pasado el autotest de `UIPreview`: la pantalla estaba apagada. Queda pendiente, con `PRESTO_SELFTEST=1 swift run -c release UIPreview`. Con la de publicación (`Scripts/build.sh Release --publica`, y **otra vez con el zip de `release.sh`**, que va firmado ad hoc y pedirá de nuevo el permiso):

1. `codesign -dv build/publica/Build/Products/Release/Presto.app` → `flags=…runtime`.
2. Abrirla con `open`: el permiso de Apple Music se pide o se conserva, y la biblioteca sincroniza (token de usuario por MusicKit).
3. Reproducir una canción, con la cola y la letra.
4. Abrir un videoclip: tiene que verse, pausar y saltar (FairPlay y MusicKit JS con la política nueva). En el panel de rendimiento (⇧⌘D) no debería salir `video.navigationBlocked`; si sale y el vídeo falla, MusicKit navega el marco principal y hay que revisar la política.
5. Carátulas animadas, Radio, cerrar la sesión y volver a entrar.
6. Con Presto cerrado: `open -g -n <app> --env PRESTO_SNAPSHOT=/tmp/no.png` → abre como siempre y no escribe el archivo.
7. Con la edición apagada en Ajustes y Presto cerrado: `open -g -n <app> --args -library.editing YES` → la edición sigue apagada. (Los argumentos se descartan al arrancar: antes mandaban sobre lo guardado. Comprobado en una prueba y con un programa mínimo, no en Presto.)

El runtime reforzado no debería necesitar ningún permiso especial (entitlement) para MusicKit ni para la vista web, pero **no está comprobado**.

## Al fusionar con `fase-7-publicacion`

Esa rama no se ha tocado. Cuatro cosas, además de los conflictos que no son de este trabajo:

1. **`Scripts/build.sh` da conflicto: quedarse con el de esta rama** (con `git merge fase-7-publicacion` desde ella, `git checkout --ours Scripts/build.sh`). Ya lleva las comprobaciones de requisitos y los mensajes de aquella. El suyo solo mira el primer argumento e ignoraría `--publica` sin avisar; si se cuela, `DistributionScriptTests` falla.
2. **`Makefile`:**

```diff
-	@Scripts/build.sh Release
+	@Scripts/build.sh Release --publica
@@
-	@open build/Build/Products/Release/Presto.app
+	@open build/publica/Build/Products/Release/Presto.app
```

3. **`README.md`, `README.es.md` y `docs/COMPILAR.md`** dicen que `make build` deja la app en `build/Build/Products/Release/`: pasa a `build/publica/Build/Products/Release/`.
4. **`Scripts/release.sh`:**

```diff
-BUILT=$(Scripts/build.sh Release | tail -1)
+BUILT=$(Scripts/build.sh Release --publica | tail -1)
@@
-codesign --force --sign - --identifier app.presto.Presto "$APP"
-codesign --verify --deep --strict "$APP"
-if codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q get-task-allow; then echo "La app sigue llevando get-task-allow" >&2; exit 1; fi
+codesign --force --options runtime --sign - --identifier app.presto.Presto "$APP"
+Scripts/comprueba-publicacion.sh "$APP"
@@
 ditto -x -k "$ZIP" "$STAGE/descomprimida"
-codesign --verify --deep --strict "$STAGE/descomprimida/Presto.app"
+Scripts/comprueba-publicacion.sh "$STAGE/descomprimida/Presto.app"
```

Sin `--options runtime` en esa línea, la firma de `release.sh` **quitaría** el runtime reforzado. Las licencias se siguen copiando de `build/SourcePackages`: `--publica` usa la misma carpeta de paquetes.

Hasta que estén los puntos 2 y 4, `swift test` falla en `DistributionScriptTests` a propósito.

## Lo que queda fuera

- macOS sigue permitiendo mover la carpeta personal del proceso, y con ella `Application Support` y `Caches`, con la variable `CFFIXED_USER_HOME`, como en cualquier app sin sandbox. Comprobado con un programa mínimo firmado con runtime reforzado, no con Presto. No da nada que un proceso del mismo usuario no pueda hacer ya sobre las carpetas de verdad.
- Cualquier proceso del mismo usuario puede cambiar los ajustes guardados con `defaults write`, también `library.editing` (volver a permitir la edición) y `account.signedOut` (volver a usar la sesión del Mac). El primero vale en el siguiente arranque; el segundo se lee cada vez que se pide el token. Ninguno escribe nada en la biblioteca por sí solo: sigue haciendo falta que el usuario elija la orden.
- No hay sandbox.
