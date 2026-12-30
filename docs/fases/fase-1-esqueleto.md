# Fase 1: esqueleto

Rama: `fase-1-esqueleto`. Empezada el 30-12-2026.

## Objetivo

Una app que abre y navega con datos reales de la cuenta: proyecto, ventana, barra lateral, navegación, cliente de la API, caché en SQLite, imágenes e instrumentación. Sin reproducción todavía.

## Decisiones y por qué

### Un paquete Swift con un módulo por responsabilidad

`Packages/PrestoKit` contiene `Metrics`, `MusicAPI`, `Store`, `Engine`, `PrestoUI` y `AppCore`. La app (`App/`) es un fichero que arranca `AppCore`.

- **Por qué:** cada módulo compila y se prueba solo con `swift test`, sin abrir Xcode, y las dependencias quedan a la vista en `Package.swift`. `PrestoUI` no puede importar `MusicAPI` ni `Store`: la interfaz solo conoce modelos de presentación.
- **Cómo deshacerlo:** fusionar módulos es mover ficheros y borrar líneas de `Package.swift`.

### La interfaz no conoce la API

`PrestoUI/DisplayModels.swift` define lo que se pinta (`MediaCard`, `Shelf`, `TrackRow`, `PageContent`…) y el protocolo `PageSource`. `AppCore` traduce las respuestas de Apple a esos modelos.

- **Por qué:** la interfaz se puede desarrollar y capturar con datos de mentira (`UIPreview`), sin red ni cuenta, y un cambio en la API de Apple no toca las vistas.

### Sin inicio de sesión: la cuenta es la del Mac

`Engine.MusicSession` pide el permiso de Apple Music al sistema y obtiene de MusicKit el token de usuario. Las peticiones de datos van por `URLSession` propio.

- **Medido:** el token de usuario tarda 20 ms la primera vez y menos de 1 ms después; la app se queda en 13 MB tras pedirlo y en 18 MB tras 21 peticiones a la API. Con las peticiones de datos de MusicKit (`MusicDataRequest`) subía a 53 MB.
- **Comprobado:** con ese token, `amp-api.music.apple.com` responde 200 a recomendaciones, escuchado recientemente, biblioteca, playlists y búsqueda.
- **Cómo deshacerlo:** el origen del token de usuario está detrás de un protocolo; el diseño alternativo con WebView está en `docs/MOTOR.md`.

### Firma con certificado local

Con firma ad hoc, macOS trata cada compilación como una app nueva y vuelve a pedir el permiso de Apple Music. Un certificado autofirmado en un llavero aparte (`~/dev/apple-music/signing/`, fuera del repositorio) lo evita.

- **Comprobado:** tras recompilar y firmar con el certificado, el permiso sigue concedido sin aviso.
- **En el repositorio:** `Scripts/build.sh` firma con el certificado solo si existe `Scripts/local-signing.env`; sin él, la app compila con firma ad hoc en cualquier Mac.

### La API de biblioteca es lenta: caché obligatoria

Medido con 17 ms de ping: 0,8–1,2 s por página de 25 elementos de la biblioteca; el catálogo, 200–300 ms. Las recomendaciones de Inicio pesan 245 KB y tardan 1,3 s.

- **Consecuencia:** toda pantalla se pinta desde la caché y se revalida en segundo plano.

### Caché de respuestas en SQLite, comprimida

`Store` guarda los bytes de cada respuesta de la API tal como llegan, comprimidos con LZFSE, bajo una clave canónica (ruta más parámetros ordenados, con tienda e idioma). También guarda el estado de la app (clave-valor).

- **Por qué bytes crudos y no tablas:** en esta fase no hay nada que consultar por campos; guardar lo que llega es lo más simple y no hay que migrar nada cuando cambie un modelo. Las tablas de la biblioteca llegan en la fase 3.
- **Por qué LZFSE:** medido con respuestas reales contra LZ4, LZBITMAP, ZLIB, Brotli y LZMA. LZ4 descomprime antes (0,035 frente a 0,114 ms para 245 KB), pero ocupa un 60 % más y SQLite tiene que leer más: la lectura completa sale igual o mejor con LZFSE (0,132 frente a 0,167 ms).
- **Medido (Release):** leer y descomprimir 19 KB cuesta 0,03 ms; 245 KB (Inicio), 0,13 ms; 910 KB, 0,33 ms. Abrir la base de datos existente, 0,7 ms. Escribir 245 KB, 1,6 ms. Con la caché llena (200 MB, 7.000 entradas) la lectura sigue en 0,13 ms.
- **Límites:** 200 MB en disco; se borra lo menos usado. Un fichero dañado o de una versión futura se recrea vacío.
- **Cómo deshacerlo:** la caché está detrás de `ResponseCache` (leer, guardar, podar). El algoritmo es una constante en `BodyCodec.swift`; cada cuerpo lleva una marca de cómo está guardado, así que cambiarlo no invalida lo ya escrito.

### Recetas de página: la misma lógica lee de la caché y de la red

`AppCore/Pages/PageRecipe.swift`. Una receta dice qué peticiones hacen falta para una pantalla y cómo se monta con las respuestas, pero no sabe de dónde salen los bytes. `RecipeRunner` la ejecuta de dos formas: contra la caché, de forma síncrona, para pintar en el primer fotograma; y contra la red, en segundo plano, guardando cada respuesta.

- **Por qué:** con dos caminos de código distintos (uno para caché y otro para red), tarde o temprano pintan cosas distintas. Así es imposible.
- **Paginación en paralelo:** si Apple dice el total (álbumes, canciones, artistas), las páginas que faltan se piden a la vez, cuatro como mucho. Si no lo dice (añadido recientemente), de una en una. Las páginas se enseñan en orden aunque lleguen desordenadas.
- **Frescura:** cada receta dice cuánto tiempo se da por buena una respuesta: 5 minutos Inicio, 2 minutos la biblioteca, 1 hora el catálogo. Dentro de ese plazo no se toca la red.
- **Mientras se recarga:** si ya hay algo pintado, no se sustituye por resultados parciales; se cambia de una vez al final.
- **Cómo deshacerlo:** `Recipes.swift` es la única tabla que une cada destino con su receta y sus plazos.

### Tienda e idioma se recuerdan entre arranques

La clave de caché lleva la tienda (`es`) y el idioma. La primera vez se le pregunta la tienda a Apple; después se guarda y la app lee la caché sin red. Una vez por arranque se comprueba en segundo plano que la tienda no ha cambiado.

- **Idioma:** el primero de los idiomas del sistema que la tienda admita. En tu caso `en-GB` sobre la tienda de España, que es lo que hace Música.

### Ventana única que no cierra la app

`Window` en lugar de `WindowGroup`: una sola ventana, y cerrarla no cierra Presto (como Música, para que siga sonando).

- **Sorpresa:** con la pantalla bloqueada macOS lanza la app sin ventana. Los modos de captura y medición piden entonces la «reapertura», que es lo que hace un clic en el Dock.

### Interfaz en SwiftUI con datos de mentira

`PrestoUI` se ha desarrollado contra `UIPreview`, un ejecutable con datos inventados y una prueba automática que simula clics y teclas dentro del propio proceso (no mueve el ratón ni necesita permisos).

- **Medido con datos de mentira (Release):** página en caché 25–59 ms; paso de scroll en rejilla de 800 álbumes, mediana 2,5 ms y máximo 20 ms; en lista de 3.000 canciones, mediana 3,7 ms.
- **Lo que no llega:** pintar una página cuesta 2–4 fotogramas, casi todo CPU de SwiftUI creando vistas. Bajar de un fotograma pide celdas de AppKit; queda para la fase de rendimiento.

### Medición dentro de la app

`PRESTO_MEASURE=/ruta.json` hace que la app recorra un guion fijo de pantallas y salga dejando los tiempos y la memoria. `Scripts/measure.sh "qué ha cambiado"` lo ejecuta tres veces en Release (una sin caché, dos con caché) con una carpeta de datos de prueba y añade una fila a `docs/MEDICIONES.md`.

- **Por qué dentro de la app:** mide lo mismo que ve el usuario (hasta que el fotograma se entrega al sistema) sin permisos de accesibilidad ni de grabación de pantalla.
- **Límite:** de noche la pantalla está bloqueada y el sistema no compone las ventanas. Esas filas llevan un 🔒 y hay que repetirlas con la pantalla encendida.

## Reparto del trabajo

La sesión principal escribió el esqueleto, `Metrics`, `Engine`, el contrato de la interfaz, `AppCore` (integración) y la medición. Tres agentes trabajaron en paralelo, cada uno en su carpeta y sin tocar git: `MusicAPI`, `Store` y `PrestoUI`. Su código se revisó y sus pruebas se volvieron a ejecutar antes de cada commit.

## Mediciones

Primera medición de la app integrada (30-12-2026, 01:16, pantalla bloqueada, con otros agentes compilando a la vez):

| Métrica | Medido | Objetivo |
| --- | --- | --- |
| Primer arranque, sin caché: Inicio pintado | 1,4 s | (depende de Apple) |
| Arranque con caché: ventana visible | 233 ms | |
| Arranque con caché: Inicio pintado | 402 ms | < 400 ms |
| Primera visita a una sección en caché | 157 ms de mediana | |
| Volver a una sección ya visitada | 78 ms de mediana | < 50 ms |
| Leer Inicio de la caché y decodificarlo | 4,4 ms | |
| Leer 3.000 canciones de la caché y decodificarlas | 65 ms | |
| Memoria de la app | 79 MB | unos 60 MB |

Dónde se va el tiempo del arranque: 32 ms hasta que empieza el código de la app, 12 ms en abrir la base de datos y montar el entorno, unos 190 ms en que SwiftUI cree la ventana y 170 ms en pintar Inicio.

Dónde se va la memoria con Inicio abierto (82 MB): 36 MB de memoria dinámica (26 MB asignados, casi todo objetos de SwiftUI, más un 29 % de fragmentación) y 31 MB de imágenes, de los que 28 MB son las cinco tarjetas grandes de la primera fila.

**Conclusión:** el arranque está en el límite, la navegación algo por encima y la memoria claramente fuera. La memoria es tope duro, así que se ataca ya, en esta misma fase.

### Dieta de memoria: de 78 a 39 MB con Inicio abierto

Dos cambios independientes, cada uno en su commit y medido por separado:

| Memoria de la app | Antes | Carátulas al tamaño justo | Más asignador compacto |
| --- | --- | --- | --- |
| Con Inicio abierto | 78 MB | 49 MB | 39 MB |
| Tras recorrer todas las secciones | 77–79 MB | 77 MB | 44–45 MB |

**1. Carátulas al tamaño del hueco (commit `ca51eb2`).** Las cinco tarjetas grandes de Inicio ocupaban 28 MB. Apple anuncia esas imágenes como 4320×1080 con un código de recorte (`cc`); para conservar esa proporción se pedían 1952×488 píxeles, y ese código devuelve un cuadrado del lado mayor: 1952×1952 para un hueco de 488.

- **Qué se hace ahora:** si el código de la plantilla indica que el servidor recorta, se pide el hueco exacto.
- **De regalo:** cada tarjeta grande descarga 31 KB en vez de 221 KB.
- **Calidad:** Álbumes sale idéntico píxel a píxel; en la fila de tarjetas grandes la diferencia media es de 0,8 sobre 255.
- **Cómo deshacerlo:** `git revert ca51eb2`.

**2. Asignador de memoria en modo compacto (commit `4f0f530`).** Tras navegar, 21 MB eran páginas vacías que el asignador del sistema no devolvía. La variable de entorno `MallocSpaceEfficient=1` lo evita, pero solo se lee al nacer el proceso: la app se vuelve a ejecutar a sí misma con ella puesta (mismo proceso, 17 ms más de arranque).

- **Riesgo:** la variable no está documentada por Apple. Si un macOS futuro la ignora, la app funciona igual y vuelve a ocupar unos 77 MB; la medición lo delataría.
- **Coste medido:** entre 0 y 12 ms más en la primera visita a una sección; el resto igual.
- **Solo en Release:** en Debug el depurador se detendría al volver a ejecutarse.
- **Descartado:** ponerla en el `Info.plist` (macOS se niega a veces a abrir la app tras recompilar) y pedirle al asignador que suelte memoria (0,1–0,2 MB).
- **Cómo deshacerlo:** `git revert 4f0f530`. Para comparar sin recompilar: `open Presto.app --env MallocSpaceEfficient=0`.

**Dónde está el suelo:** una app SwiftUI mínima con barra lateral ocupa 30 MB (23 en modo compacto). Presto en una sección vacía, 28 MB. Los modelos de las páginas visitadas, 2,7 MB.

**Otras ideas medidas y descartadas:** superficies YCbCr propias (el sistema ya decodifica las carátulas así), bajar la caché de imágenes (vaciarla libera menos de 0,5 MB) y soltar las imágenes al ocultar la ventana (5 MB como mucho).

## Pruebas

209 pruebas automáticas, todas en verde (`swift test` en `Packages/PrestoKit`):

| Módulo | Pruebas | Qué cubren |
| --- | --- | --- |
| `Metrics` | 3 | Intervalos, búfer y lectura de memoria |
| `MusicAPI` | 50 | Decodificación tolerante con respuestas reales del catálogo, claves canónicas, paginación, token de la web, reintentos, errores, cancelación |
| `Store` | 44 | Apertura, migraciones, ficheros dañados, caché, poda, estado, rendimiento |
| `PrestoUI` | 49 | Historial de navegación, estado de página, tamaños de carátula |
| `AppCore` | 63 | Recetas, lectura de caché parcial y completa, carga en paralelo, revalidación, errores con y sin caché, idioma, cambio de tienda, barra lateral |

Además: prueba automática de `UIPreview` con clics simulados, prueba real del cliente contra Apple (`PRESTO_LIVE_TESTS=1`) y la app real abierta con la cuenta y revisada con capturas (Inicio, Álbumes, Canciones, Artistas, Añadido recientemente).

## Pendiente y bloqueos

Fase cerrada el 30-12-2026 y fusionada en `main`.

Estado frente a los presupuestos (medido con la pantalla bloqueada y otros procesos compilando; hay que repetirlo con la pantalla encendida):

| Métrica | Medido | Objetivo | Dónde se ataca |
| --- | --- | --- | --- |
| Arranque con caché, Inicio pintado | 432–476 ms | < 400 ms | Fase 6 |
| Volver a una sección ya visitada | 71–86 ms | < 50 ms | Fase 3 (biblioteca en SQLite) y fase 6 |
| Memoria de la app tras navegar | 45 MB | unos 60 MB | Cumplido |

Sin comprobar por estar la pantalla bloqueada:

- Los efectos de cristal de la barra lateral y del reproductor.
- Los atajos ⌘[ y ⌘] y los clics reales en la barra lateral.
- Si con la pantalla encendida aparecen más superficies de imagen (la memoria podría subir algo).

Incidencia: durante la dieta de memoria se adjuntó un depurador a la app y macOS dejó abierta una petición de autorización de herramientas de desarrollo. Hay que cancelarla; mientras siga abierta, la herramienta `footprint` se queda colgada.
