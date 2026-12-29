# Mediciones

Velocidad y memoria tras cada cambio relevante. Máquina: MacBook Pro M1 Pro, macOS 27.3, 17 ms de ping a Apple. Cada fila es una ejecución real; la columna «commit» dice sobre qué código.

## Presupuestos

| Métrica | Objetivo |
| --- | --- |
| Arranque en frío hasta ventana con contenido | < 400 ms |
| Cambiar de sección ya visitada | < 50 ms |
| Abrir página no visitada | Esqueleto inmediato, contenido < 300 ms |
| Pulsar reproducir con la canción preparada | < 250 ms |
| Memoria total (app + proceso de audio del sistema) | < 150 MB, tope duro |

## Referencias previas a la app

| Qué | Cifra | Origen |
| --- | --- | --- |
| Music.app reproduciendo | 514–606 MB | Fase 0 |
| App vacía con MusicKit cargado y token de usuario | 13 MB | Prototipo `spikes/fixtures` |
| Lo mismo tras 21 peticiones a la API con `URLSession` | 18 MB | Prototipo `spikes/fixtures` |
| Proceso de audio del sistema reproduciendo | 70–82 MB | Fase 0 |
| Token de usuario del sistema | 20 ms la primera vez, < 1 ms después | Prototipo `spikes/fixtures` |
| API de catálogo, por petición | 200–300 ms | Prototipo `spikes/fixtures` |
| API de biblioteca, por página de 25 | 0,8–1,2 s | Prototipo `spikes/fixtures` |
| Recomendaciones de Inicio (245 KB) | 1,3 s | Prototipo `spikes/fixtures` |

## Registro

Las filas las añade `Scripts/measure.sh`, que compila en Release, abre la app en modo de medición, recorre un guion fijo de pantallas y apunta el resultado.

| Fecha | Commit | Cambio | Arranque: ventana | Arranque: contenido | Sección visitada | Memoria app | Memoria total |
| --- | --- | --- | --- | --- | --- | --- | --- |
