# Estado tras la noche del 29 al 30 de diciembre de 2026

Qué hay hecho, qué se ha medido, qué no se ha podido comprobar y qué necesita una decisión tuya. El detalle y el porqué de cada cosa están en los diarios de [fases/](fases/README.md); cómo compilar y medir, en la [guía rápida](GUIA-RAPIDA.md).

## En una frase

Las fases 1 a 6 están en `main`: la app abre, navega por tu biblioteca y por el catálogo, busca, reproduce, enseña la cola y las letras, y cabe de sobra en la memoria. **Todo se ha hecho y medido con la pantalla bloqueada y el Mac silenciado**, así que nadie ha visto la app compuesta en pantalla ni ha oído una canción entera. Eso es lo primero que te toca.

## Qué hay en cada fase

| Fase | Qué funciona | Lo más importante sin comprobar |
| --- | --- | --- |
| 1. Esqueleto | Ventana, barra lateral, historial, cliente de la API, caché en SQLite, carátulas, medidas | El cristal de la barra lateral y de la barra del reproductor |
| 2. Reproductor | Motor nativo, barra, cola, historial, volumen, teclas multimedia | Solo ha sonado una canción suelta 4 s cada vez: falta cola, siguiente, aleatorio y emisoras con sonido |
| 3. Biblioteca | Canciones, álbumes, artistas y playlists en local, con sincronización | El orden alfabético ignora «The»: valídalo |
| 4. Catálogo | Inicio, Novedades, Radio, álbum, playlist, artista con cabecera, búsqueda en biblioteca y catálogo, «Ver todo» | El teclado y ⌘F en la búsqueda con la app real |
| 5. Letras y edición | Panel de letra sincronizada y pantalla completa. Edición de biblioteca hecha y, desde el 30-12 por la mañana, encendida | Que la letra vaya a tiempo con el sonido. La edición se probó contra tu cuenta el 30-12 por la mañana (21 de 23 pasos bien; la cuenta quedó como estaba), pero nadie ha visto los menús |
| 6. Rendimiento | La canción se prepara con el ratón encima; la app suelta memoria si el sistema avisa; muestreador propio | Que posar el ratón de verdad dispare la preparación |

La fase 8 (interfaz) está terminada en su rama, sin fusionar en `main`: minirreproductor, videoclips, carátulas animadas, Ajustes, icono y el repaso de cada pantalla. Qué trae, qué se ha comprobado y qué falta: [fase-8-integracion.md](fases/fase-8-integracion.md). La fase 9 junta en `trabajo/fase-9-integracion` las doce ramas que quedaban: [fase-9-integracion.md](fases/fase-9-integracion.md). La fase 7 (README completo, compilación automática, publicar) va en otra rama. En GitHub están `main`, las fases y las primeras ramas de trabajo, algunas por detrás de la copia local; las últimas de la fase 8, no ([guía rápida](GUIA-RAPIDA.md)).

## Presupuestos

Última medición en `main` (`caecf79`, 05:15), pantalla bloqueada.

| Medida | Presupuesto | Medido | |
| --- | --- | --- | --- |
| Memoria en reposo | | 45 MB | |
| Memoria con una canción sonando | < 150 MB | 111 MB (app 43 + servicio de audio 68) | Cumple |
| Arranque con caché hasta Inicio pintado | < 400 ms | 438–446 ms | No cumple |
| Primera visita a una sección | | 79–85 ms | |
| Volver a una sección ya visitada | < 50 ms | 73–81 ms (máx. 106) | No cumple |
| Abrir un álbum | | 65–88 ms | |
| Clic → la barra enseña la canción | | 1–11 ms | |
| Clic → suena, canción sin preparar | lo menos posible | 1,3–1,5 s | |
| Clic → suena, con el ratón un rato encima | | **0,10 s** | |
| Pausa / reanudar | | 4 ms / 52–63 ms | |
| Letra de la red / de la caché | | 246–394 ms / 4 ms | |
| Pruebas automáticas | | 769 en verde | |

Los dos que no cumplen son tiempo de AppKit y SwiftUI construyendo la ventana y las páginas; el código de Presto no llega al 4 %. Está desmenuzado en [fase-6-rendimiento.md](fases/fase-6-rendimiento.md). La única mejora medida para la navegación (conservar las páginas creadas: 21 ms) cuesta 24 MB y está apartada en su rama.

## Lo que la noche ha enseñado (para el artículo)

1. **Probar contra la API de verdad encontró lo que 767 pruebas no veían.** Todas las letras salían «sin letra»: la ruta es de catálogo, pero Apple exige el token de usuario y sin él responde 404, igual que cuando no hay letra. Las pruebas con respuestas grabadas no miran cabeceras.
2. **El motor ya sabía preparar canciones desde la fase 2 y nadie se lo pedía.** Conectarlo al ratón bajó «clic → suena» de 1,35 s a 0,10 s.
3. **Medir antes de optimizar ahorró una reescritura.** El perfil dijo que ni las tarjetas, ni las carátulas, ni el código propio eran el problema de la navegación.
4. **Un experimento que funciona también se puede descartar.** Las páginas vivas bajaban la navegación a menos de la mitad y se quedaron fuera por memoria.
5. **Las herramientas del sistema para perfilar piden permisos** y una dejó un diálogo colgado. El muestreador propio vive dentro de la app y no pide nada.

## Decisiones que necesitan tu visto bueno

Todas se deshacen con un cambio pequeño; el diario de cada fase dice cuál.

1. ~~Probar la edición de la biblioteca contra tu cuenta.~~ **Hecho el 30-12 por la mañana**, con tu permiso: resultado y lo aprendido en [fase-5-letras.md](fases/fase-5-letras.md), apartado «Comprobado contra la cuenta real». Encendida por defecto desde ese mismo día, a petición tuya (`PRESTO_ALLOW_LIBRARY_WRITES=0` la apaga); los menús siguen sin haberse visto en pantalla.
2. **Preparar con el ratón encima** arranca el servicio de audio (67 MB) al posar el ratón en una canción, no al pulsarla, y la primera vez ocupa el hilo principal hasta 234 ms. Si se nota al mover el ratón, la alternativa es arrancarlo al abrir la app.
3. **Asignador de memoria en modo compacto** (`MallocSpaceEfficient`): ahorra 33 MB, cuesta 17 ms de arranque y no está documentado por Apple.
4. **Páginas vivas con límite 2**: navegación más rápida a cambio de memoria. Descartado con límite 5; con 2 no se ha medido.
5. **El artista de la biblioteca enseña sus álbumes de la biblioteca**, no su página del catálogo.
6. ~~La búsqueda en dos columnas.~~ Ahora se elige dónde buscar, en Apple Music o en tu biblioteca, como en Música.
7. **Una canción repetida en una playlist no se puede quitar** desde Presto (la API no distingue cuál).

## Qué mirar primero con la pantalla encendida

1. Abrir la app y navegar: ¿se ve bien el cristal?, ¿se siente rápida? Repetir `Scripts/measure.sh` desbloqueado: puede que los tiempos sean otros.
2. Reproducir un álbum entero con sonido: siguiente, anterior, aleatorio, cola, una emisora.
3. Posar el ratón sobre una canción un segundo y pulsarla: debería sonar al instante.
4. Abrir la letra de una canción con letra sincronizada: ¿va a tiempo? Y la pantalla completa: ¿cubre toda la ventana? En las capturas la barra lateral queda encima, pero la captura la dibuja aparte y no es fiable ahí.
5. ⌘F, escribir, flechas y Intro en la búsqueda.

## Incidencias

- **Un diálogo de autorización del sistema sigue abierto** (`SecurityAgent`): lo provocó en la fase 1 un agente que usó `lldb`. Cancélalo. Desde entonces los agentes tienen prohibidas esas herramientas.
- **Hay 20 informes de fallo de Presto** en `~/Library/Logs/DiagnosticReports`, de las pruebas de la fase 1. Se pueden borrar.
- **Tu historial de escucha:** la canción más reciente se ha reproducido unos segundos, en silencio, una docena de veces para medir. En la fase 2 un agente alteró además el orden de las últimas entradas.
- **Peticiones a tu cuenta:** solo lecturas. El agente del catálogo hizo unas 250; esta noche, la letra de tus cinco últimas canciones varias veces.
- **Una entrada borrada a mano de la caché de la app** (`~/Library/Application Support/Presto`): el «sin letra» falso que guardó la primera prueba de letras.
- La carpeta principal del repositorio queda en `main`. Las demás ramas siguen en sus copias de trabajo, en `~/dev/apple-music/presto-fase-*`.
