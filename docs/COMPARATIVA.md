# Presto frente a Música

Cómo se compara Presto con Música, el cliente de Apple, y qué ha salido. El banco está en [`Scripts/bench/`](../Scripts/bench/).

Hay una medida completa de la 0.2, del 2-1-2027, salvo la latencia de interacción y el arranque tras reiniciar, que están sin hacer.

## Reglas

- **Lo mismo para las dos.** Las dos apps se abren con la misma orden, se miran con el mismo programa y se cierran igual. Al banco se le pasan dos rutas y no sabe cuál es cuál.
- **Desde fuera.** No se usa ningún contador interno de Presto. Todo sale de lo que macOS cuenta de cualquier proceso: la lista de ventanas, la memoria, el procesador y, para la latencia, la imagen de la ventana.
- **Por turnos.** En cada ronda se miden las dos, y la que va primero cambia de una ronda a otra.
- **Se descarta por reglas fijadas antes.** Una pasada se marca como contaminada si el resto del Mac ocupaba más de un núcleo, si alguien tocó el ratón o el teclado durante el reposo, si el Mac iba con batería, en bajo consumo, caliente o con la pantalla bloqueada, o si la app no enseñó su ventana. Las marcadas no entran en la tabla, sean de la app que sean, y el resumen dice cuántas hubo y por qué.

## Resultados

Una celda vacía es una medida sin hacer, no un cero.

| | |
| --- | --- |
| Máquina | MacBook Pro (MacBookPro18,3), Apple M1 Pro, 10 núcleos, 32 GB |
| macOS | 27.3.1 (26C91) |
| Música | 1.7.3 |
| Presto | 0.2.0 |
| Fecha | 2-1-2027, de 12:29 a 13:22 |
| Resto del Mac durante la medida | mediana 0,27 núcleos ocupados, máximo 1,37 |
| Pasadas (contaminadas) | 50 (3) |
| Condiciones | las dos en Inicio, nada sonando. **Ventanas de distinto tamaño:** Música, 1238 × 949; Presto, 1218 × 629 |

Cada celda lleva la mediana, el rango del 25 al 75 %, el percentil 90 y el número de pasadas. Menos es mejor en todas. Las filas con cuatro pasadas son pocas para afirmar nada en firme.

| Métrica | Música | Presto | Presto ÷ Música |
| --- | --- | --- | --- |
| Arranque en frío: ventana (ms) | **1071** (1057–1112; P90 1231; n=10) | **730** (727–735; P90 743; n=8) | 0,68 × · menos en Presto |
| Arranque en frío: procesador asentado (ms) | **3021** (2955–3300; P90 3674; n=10) | **845** (816–853; P90 865; n=8) | 0,28 × · menos en Presto |
| Arranque en frío: procesador gastado hasta asentarse (s) | **2,97** (2,92–3,33; P90 3,61; n=10) | **0,77** (0,76–0,78; P90 0,79; n=8) | 0,26 × · menos en Presto |
| Arranque en caliente: ventana (ms) | **1081** (1071–1090; P90 1094; n=10) | **739** (729–739; P90 746; n=10) | 0,68 × · menos en Presto |
| Arranque en caliente: procesador asentado (ms) | **3016** (2895–3128; P90 3143; n=10) | **849** (772–859; P90 893; n=10) | 0,28 × · menos en Presto |
| Arranque en caliente: procesador gastado hasta asentarse (s) | **2,87** (2,79–2,89; P90 2,91; n=10) | **0,77** (0,73–0,78; P90 0,80; n=10) | 0,27 × · menos en Presto |
| Memoria recién abierta, solo la app (MB) | **324** (320–328; P90 335; n=5) | **82,8** (82,7–82,8; P90 83,0; n=4) | 0,26 × · pocas pasadas para afirmarlo |
| Memoria recién abierta, app y procesos propios (MB) | **327** (323–330; P90 337; n=5) | **130** (130–130; P90 130; n=4) | 0,40 × · pocas pasadas para afirmarlo |
| Memoria recién abierta, con servicios del sistema (MB) | **374** (371–378; P90 385; n=5) | **130** (130–130; P90 130; n=4) | 0,35 × · pocas pasadas para afirmarlo |
| Memoria tras el primer minuto, solo la app (MB) | **268** (263–270; P90 304; n=5) | **82,6** (82,5–82,7; P90 82,9; n=4) | 0,31 × · pocas pasadas para afirmarlo |
| Memoria tras el primer minuto, app y procesos propios (MB) | **270** (265–272; P90 306; n=5) | **130** (129–130; P90 131; n=4) | 0,48 × · pocas pasadas para afirmarlo |
| Memoria tras el primer minuto, con servicios del sistema (MB) | **318** (313–320; P90 354; n=5) | **130** (129–130; P90 131; n=4) | 0,41 × · pocas pasadas para afirmarlo |
| Memoria al final, solo la app (MB) | **226** (222–231; P90 232; n=5) | **98,7** (98,6–98,8; P90 98,8; n=4) | 0,44 × · pocas pasadas para afirmarlo |
| Memoria al final, app y procesos propios (MB) | **229** (225–233; P90 234; n=5) | **190** (189–190; P90 190; n=4) | 0,83 × · pocas pasadas para afirmarlo |
| Memoria al final, con servicios del sistema (MB) | **276** (272–281; P90 282; n=5) | **190** (189–190; P90 190; n=4) | 0,69 × · pocas pasadas para afirmarlo |
| Primer minuto: procesador, todo sumado (% de un núcleo) | **3,40** (3,25–3,64; P90 3,65; n=5) | **0,08** (0,07–0,12; P90 0,20; n=4) | 0,02 × · pocas pasadas para afirmarlo |
| Primer minuto: despertares por segundo | **5,20** (4,92–5,39; P90 5,75; n=5) | **0,45** (0,40–0,51; P90 0,56; n=4) | 0,09 × · pocas pasadas para afirmarlo |
| Reposo detrás: procesador, todo sumado (% de un núcleo) | **0,14** (0,14–0,14; P90 0,14; n=5) | **0,02** (0,02–0,02; P90 0,02; n=4) | 0,15 × · pocas pasadas para afirmarlo |
| Reposo detrás: despertares por segundo | **1,55** (1,50–1,58; P90 1,58; n=5) | **0,14** (0,13–0,16; P90 0,18; n=4) | 0,09 × · pocas pasadas para afirmarlo |
| Reposo delante: procesador, todo sumado (% de un núcleo) | **0,18** (0,17–0,18; P90 0,18; n=5) | **9,68** (9,57–9,82; P90 9,92; n=4) | 54,4 × · pocas pasadas para afirmarlo |
| Reposo delante: despertares por segundo | **1,48** (1,45–1,50; P90 1,60; n=5) | **61,9** (61,8–61,9; P90 61,9; n=4) | 41,8 × · pocas pasadas para afirmarlo |
| Hilos, todo sumado | **27,0** (27,0–28,0; P90 28,0; n=5) | **8,00** (8,00–8,00; P90 8,00; n=4) | 0,30 × · pocas pasadas para afirmarlo |
| Tamaño en disco (MB) | 62,8 | 35,9 | 0,57 × |

El arranque tras reiniciar el Mac está sin medir.

**What to read with care** (notes of January 2, 2027):

- The windows were not the same size, so the memory rows favor Presto somewhat. They have not been measured again.
- In «Reposo delante» Presto was playing two moving covers and Music none, so that row does not compare the same thing. The next table does.
- After this measurement, a cover stays still until at least half of it shows. The 0.2.0 that is published has that change; the one in the table does not.

### Moving covers

Same window (1238 × 949), nothing playing, % of a core. One stretch for each row: 60 s of Music, 30 s of Presto. Stretches with the mouse moving or another app in front were thrown away.

| Page | App | Covers moving | App | Video decoding | App + decoding | WindowServer |
| --- | --- | --- | --- | --- | --- | --- |
| A playlist with a moving cover | Music | 1 | 4.3 | 3.0 | **7.3** | 13.5 |
| The same playlist | Presto 0.2 | 1 | 2.2 | 1.9 | **4.1** | 11.7 |
| Home | Music | 4 | 10.8 | 9.2 | **20.0** | 34.8 |
| Home | Presto 0.2 | 1 | 2.7 | 2.5 | **5.2** | 10.7 |
| Home | Presto, before the half rule | 2 | 4.4 | 4.6 | **9.0** | 19.7 |

On Home it is about 5 % for each cover in both apps. With moving covers turned off, Presto stays at 0.0 %. Nearly all of its time is the system's video player, 30 frames a second for each cover.

### 0.1 against 0.2

Same day, launches in turns, medians of 8 to 10 runs.

| Cold launch | 0.1 | 0.2 |
| --- | --- | --- |
| Window (ms) | 705 | 728 (cannot be told apart) |
| Processor settled (ms) | 714 | 843 |
| Processor spent until settled (s) | 0.63 | 0.77 |

On December 31 the window of 0.1 took 630 ms, so most of the difference with that day's table is the Mac and not the version. That table, with 0.1 against Music, is in the history of this file.

Memoria por proceso, tras el primer minuto:

| App | Proceso | Por qué cuenta | MB (mediana) | Antes de abrir la app |
| --- | --- | --- | --- | --- |
| Música | Music | la app | 268 | no existía |
| Música | AMPLibraryAgent | servicio del sistema de su lista | 37,0 | ya vivía, con 37,1 MB |
| Música | AMPArtworkAgent | servicio del sistema de su lista | 6,75 | ya vivía, con 6,75 MB |
| Música | AMPDeviceDiscoveryAgent | servicio del sistema de su lista | 3,64 | ya vivía, con 3,69 MB |
| Música | SetStoreUpdateService | trabaja por su cuenta | 2,59 | no existía |
| Presto | Presto | la app | 82,6 | no existía |
| Presto | RemotePlayerService | trabaja por su cuenta | 45,1 | no existía |
| Presto | AMPLibraryAgent | **no se suma**: vigilado | 37,0 | ya vivía, con 37,1 MB |
| Presto | AMPArtworkAgent | **no se suma**: vigilado | 6,75 | ya vivía, con 6,75 MB |
| Presto | AMPDeviceDiscoveryAgent | **no se suma**: vigilado | 3,64 | ya vivía, con 3,69 MB |
| Presto | SetStoreUpdateService | trabaja por su cuenta | 2,06 | no existía |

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

**Estado:** el analizador y la grabación están comprobados con una app testigo. Los clics automáticos están escritos pero sin probar, porque necesitan el permiso de accesibilidad. Tampoco se ha probado de principio a fin la detección del clic que da otro.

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
  --b-env PRESTO_ROUTE=home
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
