# Mediciones

Velocidad y memoria tras cada cambio relevante. Máquina: MacBook Pro M1 Pro, macOS 27.3, 17 ms de ping a Apple. Cada fila es una ejecución real; la columna «commit» dice sobre qué código.

## Presupuestos

| Métrica | Objetivo |
| --- | --- |
| Arranque en frío hasta ventana con contenido | < 400 ms |
| Cambiar de sección ya visitada | < 50 ms |
| Abrir página no visitada | Esqueleto inmediato, contenido < 300 ms |
| Pulsar reproducir con la canción preparada | < 250 ms |
| Memoria total (app + proceso de audio del sistema) | < 150 MB. Era un tope; desde las carátulas animadas es una referencia |

## Referencias previas a la app

| Qué | Cifra | Origen |
| --- | --- | --- |
| Música reproduciendo | 514–606 MB | Fase 0. Lectura suelta, sin método: no sirve para comparar |
| App vacía con MusicKit cargado y token de usuario | 13 MB | Prototipo de la fase 0 |
| Lo mismo tras 21 peticiones a la API con `URLSession` | 18 MB | Prototipo de la fase 0 |
| Proceso de audio del sistema reproduciendo | 70–82 MB | Fase 0 |
| Token de usuario del sistema | 20 ms la primera vez, < 1 ms después | Prototipo de la fase 0 |
| API de catálogo, por petición | 200–300 ms | Prototipo de la fase 0 |
| API de biblioteca, por página de 25 | 0,8–1,2 s | Prototipo de la fase 0 |
| Recomendaciones de Inicio (245 KB) | 1,3 s | Prototipo de la fase 0 |

## Registro

Cada fila la añade `Scripts/measure.sh --con-mi-cuenta "qué ha cambiado"`. Compila en Release, abre la app tres veces con una carpeta de datos de prueba (una sin nada guardado y dos con caché) y recorre siempre el mismo guion: Inicio, primera visita a Añadido recientemente, Álbumes, Canciones y Artistas, vuelta por todas, y abrir un álbum, volver y abrirlo otra vez. El detalle de cada medición queda en `docs/mediciones/`. En esos archivos, el tamaño de la biblioteca (`sync`: canciones, álbumes, artistas, playlists y pistas) está redondeado a mano; todo lo demás es lo medido.

Cómo leer las columnas:

- **Sin caché: contenido.** Primer arranque de la app, sin nada guardado: desde que nace el proceso hasta que Inicio está pintado con datos de la red. Depende sobre todo de Apple (token de la web, tienda y recomendaciones).
- **Ventana** y **Contenido.** Arranque con caché: desde que nace el proceso hasta que la ventana es visible y hasta que Inicio está pintado con lo guardado. El objetivo es menos de 400 ms.
- **Primera visita.** Abrir por primera vez en esa sesión una sección que está en la caché en disco: leer, descomprimir, decodificar y pintar.
- **Ya visitada.** Volver a una sección abierta antes en esa sesión. El objetivo es menos de 50 ms.
- **Álbum.** Abrir un álbum de la biblioteca que está en la caché.
- **App** y **Total.** Memoria de Presto y memoria de Presto más el proceso de audio del sistema, tras todo el recorrido. Sin reproducir nada el proceso de audio no existe y el total coincide con la app.

Los tiempos de pintado son mediana y máximo del recorrido. Un 🔒 en la descripción indica que la medición se hizo con la pantalla bloqueada: el sistema no compone las ventanas y los tiempos de pintado pueden salir distintos de los reales; sirven para comparar entre sí.

**Ninguna fila es de la 0.1.** La última, `caecf79`, es de la fase 6, anterior a la interfaz actual. La 0.1 se ha medido con otro método, desde fuera y contra Música: está en [COMPARATIVA.md](COMPARATIVA.md).

| Fecha | Commit | Cambio | Sin caché: contenido | Ventana | Contenido | Primera visita | Ya visitada | Álbum | App | Total |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 30-12 01:16 | `1b16958+cambios` | Fase 1: app integrada, sin optimizar 🔒 | 1381 ms | 233 ms | 402 ms | 157 ms (máx. 212 ms) | 78 ms (máx. 296 ms) | 131 ms (máx. 192 ms) | 79 MB | 162 MB |
| 30-12 02:12 | `ca51eb2` | Carátulas: pedir el hueco exacto cuando el servidor recorta 🔒 | 2158 ms | 270 ms | 476 ms | 105 ms (máx. 140 ms) | 86 ms (máx. 103 ms) | 86 ms (máx. 90 ms) | 77 MB | 77 MB |
| 30-12 02:13 | `4f0f530` | Asignador de memoria en modo compacto 🔒 | 2485 ms | 268 ms | 432 ms | 109 ms (máx. 142 ms) | 71 ms (máx. 99 ms) | 77 ms (máx. 90 ms) | 45 MB | 45 MB |
| 30-12 02:54 | `185a65e` | Fase 3: biblioteca desde SQLite, con la dieta de memoria 🔒 | 2999 ms | 269 ms | 446 ms | 84 ms (máx. 90 ms) | 75 ms (máx. 97 ms) | 89 ms (máx. 93 ms) | 44 MB | 44 MB |
| 30-12 03:06 | `cb2fcb1` | Fase 2: interfaz completa del reproductor unida al motor 🔒 | 1302 ms | 256 ms | 438 ms | 117 ms (máx. 148 ms) | 77 ms (máx. 104 ms) | 86 ms (máx. 91 ms) | 46 MB | 46 MB |
| 30-12 03:18 | `abdde41` | Fases 1 a 4 juntas: reproductor, biblioteca local y catálogo 🔒 | 1694 ms | 273 ms | 461 ms | 82 ms (máx. 86 ms) | 77 ms (máx. 99 ms) | 87 ms (máx. 91 ms) | 45 MB | 45 MB |
| 30-12 04:10 | `4b8e0c0` | Fase 4 completa: búsqueda y cabecera de artista 🔒 | 3014 ms | 258 ms | 437 ms | 84 ms (máx. 87 ms) | 77 ms (máx. 95 ms) | 84 ms (máx. 84 ms) | 46 MB | 46 MB |
| 30-12 04:22 | `dc17bef` | Fase 6: preparación con el ratón, avisos de memoria y muestreador 🔒 | 1440 ms | 258 ms | 439 ms | 79 ms (máx. 94 ms) | 83 ms (máx. 100 ms) | 90 ms (máx. 90 ms) | 45 MB | 45 MB |
| 30-12 05:07 | `104bfe5` | Fase 5 completa: letras, edición, búsqueda y fase 6 🔒 | 1474 ms | 258 ms | 438 ms | 79 ms (máx. 86 ms) | 81 ms (máx. 106 ms) | 88 ms (máx. 92 ms) | 46 MB | 46 MB |
| 30-12 05:15 | `caecf79` | main con las fases 1 a 6 🔒 | 2200 ms | 267 ms | 446 ms | 85 ms (máx. 86 ms) | 73 ms (máx. 106 ms) | 65 ms (máx. 88 ms) | 45 MB | 45 MB |
