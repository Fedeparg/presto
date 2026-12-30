# Fase 5: edición y letras

Rama: `fase-5-letras`. Empezada el 30-12-2026. De momento solo contiene el módulo de letras; la interfaz y la edición de la biblioteca están pendientes.

## Objetivo

Letras estáticas, sincronizadas por línea y sincronizadas por palabra, como en el cliente oficial. Y las operaciones de edición: añadir a la biblioteca, favoritos y playlists.

## Qué se sabe de la API (investigado, solo lectura)

- Una sola ruta basta: `/v1/catalog/{tienda}/songs/{id}/syllable-lyrics`. Si la canción no tiene tiempos por palabra, devuelve la versión por línea o la estática. Pesa 4–6 KB y tarda unos 250 ms.
- Funciona con las mismas cabeceras que el resto de la app, sin nada especial.
- Las canciones de la biblioteca hay que pedirlas por su identificador de catálogo. Sin letra, responde 404.
- De 16 canciones probadas, 5 tenían letra por palabra y 11 por línea.
- El formato es TTML (XML) con **cuatro formatos de tiempo distintos**, a veces mezclados en un mismo fichero: `9.147`, `1:25.193`, `5.293s` y `00:00:03.412`.
- Con `extend=ttmlLocalizations` llegan traducción y pronunciación.

## Decisiones y por qué

### Módulo propio, solo con Foundation

`Lyrics` no depende de nada del proyecto: recibe bytes y devuelve un modelo.

- **Por qué:** se prueba solo y se puede conectar tanto a la interfaz como al reproductor sin arrastrar dependencias.

### Modelo compacto

Todo el texto de la letra vive en un único bloque UTF-8; cada línea ocupa 48 bytes y cada sílaba 16, con los tiempos en milisegundos como enteros.

- **Por qué (medido):** una letra de 80 líneas y 688 sílabas ocupa 20,8 KB; con una cadena de texto por sílaba serían 48 KB. Con traducción y pronunciación, 46 KB frente a 96 KB.

### Tiempos con aritmética entera

El analizador de tiempos no pasa por números decimales en coma flotante.

- **Por qué:** un redondeo de un milisegundo desordena sílabas contiguas.

### `XMLParser` del sistema

- **Por qué (medido):** analizar una letra por palabra cuesta 2 ms y 5 ms con traducción. Un analizador propio no compensaría mantenerlo.
- **Seguridad:** se rechaza cualquier `<!DOCTYPE` y no se resuelven entidades externas.

### La interfaz no pregunta 60 veces por segundo

`lyrics.moment(at:)` devuelve qué líneas y qué sílaba están activas y **cuándo es el próximo cambio**. La interfaz programa un único aviso para ese instante.

- **Por qué:** un temporizador por fotograma gasta batería y CPU aunque no cambie nada. La consulta cuesta 23–58 ns y no reserva memoria.
- **Pausas instrumentales:** `gap` dice que hay un hueco y cuánto dura, para enseñar los puntos de espera como hace Música.

### Tolerante con lo inesperado

Una línea con tiempos rotos se descarta y se cuenta; atributos desconocidos se ignoran; un TTML sin tiempos da letra estática. Solo falla con XML ilegible.

## Mediciones

En Release, mediana de 101 repeticiones:

| Letra | Analizar | Consulta de posición |
| --- | --- | --- |
| La mayor de las de prueba (5 KB) | 0,25 ms | 23–26 ns |
| 80 líneas por palabra (41 KB) | 2,3 ms | 58 ns |
| 80 líneas con traducción y pronunciación (102 KB) | 5,0 ms | 58 ns |

Comprobado además contra 32 letras reales completas (fuera del repositorio, sin copiar texto): 0 líneas descartadas; la mayor, de 79 KB, se analiza en 3,7 ms.

## Pruebas

42 pruebas: los cuatro formatos de tiempo y entradas rotas, cada respuesta de ejemplo con valores concretos, espacios entre palabras y sílabas, XML truncado, y un recorrido milisegundo a milisegundo que comprueba que el «próximo cambio» nunca se salta un cambio real.

Las respuestas de ejemplo son reales en estructura y tiempos, pero **el texto está sustituido por palabras de relleno**: las letras tienen derechos de autor y este repositorio se publicará.

## Sin comprobar

- Letras de derecha a izquierda (árabe, hebreo): solo una prueba inventada.
- Qué lado de la pantalla usa Apple para cada voz cuando hay más de dos cantantes.
- Si en audio espacial la letra va desplazada (el TTML trae un desfase aparte que se ignora).
- Todo lo visual: aún no hay interfaz de letras.

## Pendiente

- Petición de letras en `MusicAPI` y caché.
- Panel de letras y vista a pantalla completa.
- Edición de la biblioteca. **Bloqueo:** probarla modifica la cuenta real, así que necesita permiso expreso.
