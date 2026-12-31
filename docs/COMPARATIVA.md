# Presto frente a Música

Cómo se compara Presto con Música, el cliente de Apple, y qué ha salido. El banco está en [`Scripts/bench/`](../Scripts/bench/).

<!-- CIFRAS-0.1: rellenar las tres tablas de «Resultados» y quitar este aviso -->
**Todavía no hay resultados: están pendientes.** Las tablas de abajo están vacías a propósito. Se rellenarán con una medida de la versión final, hecha en las condiciones que se describen aquí.

## Reglas

- **Lo mismo para las dos.** Las dos apps se abren con la misma orden, se miran con el mismo programa y se cierran igual. Al banco se le pasan dos rutas y no sabe cuál es cuál.
- **Desde fuera.** No se usa ningún contador interno de Presto. Todo sale de lo que macOS cuenta de cualquier proceso: la lista de ventanas, la memoria, el procesador y, para la latencia, la imagen de la ventana.
- **Por turnos.** En cada ronda se miden las dos, y la que va primero cambia de una ronda a otra.
- **Se descarta por reglas fijadas antes.** Una pasada se marca como contaminada si el resto del Mac ocupaba más de un núcleo, si alguien tocó el ratón o el teclado durante el reposo, si el Mac iba con batería, en bajo consumo, caliente o con la pantalla bloqueada, o si la app no enseñó su ventana. Las marcadas no entran en la tabla, sean de la app que sean, y el resumen dice cuántas hubo y por qué.

## Resultados

**Pendiente de medir.** Una celda vacía es una medida sin hacer, no un cero.

| | |
| --- | --- |
| Máquina | |
| macOS | |
| Música | |
| Presto | |
| Fecha | |
| Resto del Mac durante la medida | |
| Pasadas (contaminadas) | |

Cada celda lleva la mediana, el rango del 25 al 75 %, el percentil 90 y el número de pasadas. Menos es mejor en todas.

| Métrica | Música | Presto | Presto ÷ Música |
| --- | --- | --- | --- |
| Arranque tras reiniciar el Mac: ventana (ms) | | | |
| Arranque en frío: ventana (ms) | | | |
| Arranque en frío: procesador asentado (ms) | | | |
| Arranque en frío: procesador gastado hasta asentarse (s) | | | |
| Arranque en caliente: ventana (ms) | | | |
| Arranque en caliente: procesador asentado (ms) | | | |
| Arranque en caliente: procesador gastado hasta asentarse (s) | | | |
| Memoria recién abierta, solo la app (MB) | | | |
| Memoria recién abierta, app y procesos propios (MB) | | | |
| Memoria recién abierta, con servicios del sistema (MB) | | | |
| Memoria tras el primer minuto, solo la app (MB) | | | |
| Memoria tras el primer minuto, app y procesos propios (MB) | | | |
| Memoria tras el primer minuto, con servicios del sistema (MB) | | | |
| Primer minuto: procesador (% de un núcleo) | | | |
| Reposo detrás: procesador (% de un núcleo) | | | |
| Reposo detrás: despertares por segundo | | | |
| Reposo delante: procesador (% de un núcleo) | | | |
| Reposo delante: despertares por segundo | | | |
| Hilos | | | |
| Tamaño en disco (MB) | | | |

Latencia de interacción, en milisegundos desde el clic:

| Acción | App | Primer cambio | Casi completo | Estable | Descartadas |
| --- | --- | --- | --- | --- | --- |
| Biblioteca: pasar de Álbumes a Artistas | Música | | | | |
| Biblioteca: pasar de Álbumes a Artistas | Presto | | | | |
| Biblioteca: abrir un álbum | Música | | | | |
| Biblioteca: abrir un álbum | Presto | | | | |
| Catálogo: abrir Novedades | Música | | | | |
| Catálogo: abrir Novedades | Presto | | | | |
| Catálogo: buscar | Música | | | | |
| Catálogo: buscar | Presto | | | | |

## Qué significa cada cosa

### Arranque

El reloj se pone a cero justo antes de ejecutar `open -g -n App.app`. `-g` pide que se abra sin quitar el foco, pero una app puede ponerse delante ella sola; el resumen dice cuántas veces lo hizo cada una.

- **Ventana:** la lista de ventanas de macOS enseña una ventana normal de la app, visible y de al menos 200 × 200 puntos. Se mira cada 2 ms más lo que tarde la consulta; el hueco más largo entre dos miradas queda apuntado en cada pasada, y es el error máximo.
- **Procesador asentado:** empieza el primer segundo entero en que la app y todo lo que se le suma gastan menos del 10 % de un núcleo, contado desde que hay ventana. Si no llega en 30 s, la pasada se queda sin esa cifra y el resumen lo avisa, porque dejarla fuera favorece a esa app.
- **Procesador gastado:** segundos de procesador consumidos hasta ese momento.

Los tres tipos de arranque:

- **En caliente:** se abre 3 s después de haberla cerrado.
- **En frío:** la app lleva al menos dos minutos cerrada y en ese rato se ha usado la otra. **No es un arranque con el disco sin leer:** macOS conserva en memoria lo que leyó hace poco, y vaciarlo exige permisos de administrador y perjudica a quien esté usando el Mac. Además, algunos servicios que usa Música siguen vivos entre un arranque y otro; cada pasada apunta cuáles.
- **Tras reiniciar:** el frío de verdad. Se reinicia el Mac, se inicia sesión, se espera a que se calme y se abre cada app una vez. La segunda se encuentra ya en memoria parte de lo que comparten, así que hay que repetirlo cambiando el orden.

### Memoria

Es la «huella física», la misma cifra que da el Monitor de Actividad en la columna Memoria. Se toma 10 s después de que salga la ventana y un minuto más tarde. Hay tres sumas, porque ninguna sola es justa:

1. **Solo la app.** Su proceso principal.
2. **App y procesos propios.** Añade los que ha lanzado ella y los que macOS apunta a su nombre (los de WebKit y otros auxiliares, que no cuelgan de ella pero trabajan por su cuenta; es el criterio con el que los agrupa el Monitor de Actividad).
3. **Con servicios del sistema.** Añade los servicios que esa app necesita para funcionar y que macOS lanza aparte: para Música, los agentes `AMP…Agent`, que llevan su biblioteca, sus carátulas y sus dispositivos; para Presto, `RemotePlayerService`, el proceso que reproduce el audio, que no existe mientras no suene nada.

La tercera suma es discutible para Música: esos agentes pueden estar vivos aunque Música esté cerrada. Por eso el resumen los desglosa uno a uno, dice si ya vivían antes de abrir la app y enseña los mismos servicios en las dos apps. También nombra los procesos que nacieron mientras la app estaba abierta y no se le sumaron.

### Reposo

Media de 60 s sin tocar nada, por diferencia del tiempo de procesador acumulado al empezar y al acabar. Hay tres fases: el primer minuto (con el trabajo que la app deja para después de abrirse), un minuto detrás y un minuto delante. «Detrás» es que otra app está delante, aunque la ventana se vea; el resumen dice qué parte de la ventana estaba a la vista, porque una app tapada pinta menos. Los despertares son las veces por segundo que la app saca al procesador del descanso.

El tamaño en disco y los hilos son contexto. El de Música engaña: buena parte de su código está en bibliotecas de macOS que no cuentan en el tamaño de la app.

### Diferencias

La última columna divide las medianas. Solo dice que una app gana cuando el intervalo del 95 % de la diferencia de medianas (por remuestreo) no incluye el cero; si lo incluye, dice «no se distinguen», y con menos de cinco pasadas no afirma nada.

### Latencia de interacción

Se graba la ventana a 60 fotogramas por segundo y se mira cuándo cambia la imagen:

- **Primer cambio:** el primer fotograma distinto después del clic. Puede ser solo el botón que se ilumina.
- **Casi completo:** desde cuándo la ventana es igual a la final salvo, como mucho, el 5 % de lo que cambió. Es lo más parecido a «ya está».
- **Estable:** el último cambio antes de un segundo entero de quietud.

El clic y los fotogramas usan el mismo reloj, así que el retardo entre uno y otro sí se mide, con un error de un fotograma (17 ms). Si el clic lo da una persona u otra herramienta, el banco sabe cuándo fue preguntando a macOS cuánto hace del último clic. Si esa herramienta no pasa por la entrada normal del sistema, ese dato no existe y el banco se niega a medir.

**Estado:** el analizador y la grabación están comprobados con una app testigo. Los clics automáticos están escritos pero sin probar, porque necesitan el permiso de accesibilidad. Tampoco se ha probado de principio a fin la detección del clic que da otro, ni la fase de reposo delante.

## Lo que este banco no mide

- **Una ventana no es contenido.** «Ventana» dice cuándo aparece, no cuándo se puede usar: puede salir vacía. «Procesador asentado» da una pista, pero espera a la red sin gastar procesador y no lo ve.
- **La red.** Las páginas del catálogo dependen de los servidores de Apple, y cada app pide cosas distintas. Por eso la biblioteca y el catálogo van por separado, y el catálogo se repite varias veces.
- **La latencia entera.** No cuenta el retardo del ratón ni el del monitor, iguales para las dos. Un vídeo o una carátula animada impiden que la ventana se estabilice; se pueden dejar zonas fuera con `--ignorar`, las mismas en las dos apps.
- **Lo que gasta macOS por cada app.** El trabajo de pintar lo hace WindowServer y el de reproducir, servicios comunes. El resumen da el gasto de WindowServer, que es de todo el Mac.
- **Lo que cada app sabe hacer.** Música gestiona archivos locales, dispositivos y compras; Presto no. Parte de la diferencia es esa.
- **Otros Macs.** Es una máquina, una cuenta y una biblioteca.

## Cómo repetirlo

### Antes de medir

- El Mac enchufado, sin bajo consumo, frío y sin nada trabajando: ni compilaciones, ni copias de seguridad, ni Spotlight indexando. Nadie lo toca hasta que acabe: las dos apps se abren y se cierran decenas de veces, y sus ventanas pueden salir encima de lo que haya.
- La misma sesión, la pantalla encendida, un solo escritorio y ninguna app a pantalla completa. macOS devuelve cada ventana al escritorio en que se cerró, y si no es el que se ve, no cuenta como abierta.
- Las dos apps cerradas. El banco se niega a empezar si alguna está abierta, y no cierra nada que no haya abierto.
- La misma cuenta, la misma red y la biblioteca ya sincronizada en las dos. A Presto se le da una carpeta de datos aparte (`PRESTO_DATA_DIR`): hay que abrirlo una vez con ella, esperar a que termine de sincronizar y cerrarlo. Con la carpeta vacía se mediría una primera instalación contra una Música con años de caché.
- Las dos con la ventana del mismo tamaño y en la misma sección. El resumen apunta el tamaño; la sección hay que comprobarla a ojo. Presto se abre donde diga `PRESTO_ROUTE`.
- Nada sonando, y ningún aviso pendiente en ninguna de las dos (novedades, permisos, actualizaciones).

### La medida

Las variables `PRESTO_…` solo existen en la variante de desarrollo, así que se mide la de `Scripts/build.sh Release` (`build/Build/Products/Release/Presto.app`). La que se publica es el mismo código sin los modos de prueba y con el runtime reforzado.

```bash
Scripts/bench/prueba.sh        # comprueba el banco con una app testigo, unos dos minutos; con --sin-ventanas no abre nada

Scripts/bench/compare.sh \
  --a /System/Applications/Music.app --a-nombre Música \
  --a-ayudantes '^AMP[A-Z].*Agent$' \
  --b "$PWD/build/Build/Products/Release/Presto.app" --b-ayudantes '^RemotePlayerService$' \
  --b-env PRESTO_DATA_DIR=/ruta/datos-de-prueba \
  --b-env PRESTO_ALLOW_LIBRARY_WRITES=0 \
  --b-env PRESTO_ROUTE=library-albums
```

Tarda alrededor de una hora y deja un JSON por pasada y `resumen.md` en `build/comparativa/`. Durante el reposo pone delante cada app; con `--sin-delante` no lo hace, y se queda sin esa fase. Con `--plan` dice cuánto tardaría sin abrir nada, y `--ayuda` enseña el resto de opciones. Antes de empezar mira las condiciones del Mac y, si invalidarían la medida, no arranca.

Para el arranque tras reiniciar, dos veces y cambiando el orden:

```bash
Scripts/bench/compare.sh … --tras-reiniciar --primero a
# reiniciar otra vez
Scripts/bench/compare.sh … --tras-reiniciar --primero b
```

### La latencia

Pide dos permisos de macOS, que se conceden a la app desde la que se lanza el banco (Terminal, por ejemplo): grabación de pantalla y, solo si los clics los da el banco, accesibilidad. El banco los comprueba sin pedirlos:

```bash
BANCO=$(Scripts/bench/compila.sh build/comparativa)
$BANCO permisos
```

Con la app ya abierta, delante y quieta, y un perfil por app:

```bash
$BANCO perfil --app /System/Applications/Music.app --nombre Música --salida build/comparativa/musica.perfil

# el clic lo da una persona u otra herramienta, cuando el banco diga LISTO
$BANCO latencia --perfil build/comparativa/musica.perfil --accion "Biblioteca: abrir un álbum" \
  --disparo clic-externo --salida CARPETA/latencia-album-musica-1.json

# el clic lo da el banco, en un punto de la ventana en tantos por uno
… --disparo clic:0.45,0.40
```

`--disparo tecla-externa` cuenta desde la última tecla, para la búsqueda. Si los JSON se dejan en la carpeta de una medida, `$BANCO informe --carpeta CARPETA` los añade a su resumen. La imagen de la ventana no se guarda, salvo que se pida con `--grabacion FICHERO`.
