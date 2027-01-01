# Presto frente a Música

Cómo se compara Presto con Música, el cliente de Apple, y qué ha salido. El banco está en [`Scripts/bench/`](../Scripts/bench/).

Hay una medida completa, del 31-12-2026, salvo la latencia de interacción y el arranque tras reiniciar, que están sin hacer.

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
| Presto | 0.1.0 |
| Fecha | 31-12-2026, de 21:45 a 22:36 |
| Resto del Mac durante la medida | mediana 0,43 núcleos ocupados, máximo 1,16 |
| Pasadas (contaminadas) | 49 (3) |
| Condiciones | las dos en Inicio, ventana de 1512 × 949, nada sonando |

Cada celda lleva la mediana, el rango del 25 al 75 %, el percentil 90 y el número de pasadas. Menos es mejor en todas. Las filas con cuatro pasadas son pocas para afirmar nada en firme.

| Métrica | Música | Presto | Presto ÷ Música |
| --- | --- | --- | --- |
| Arranque en frío: ventana (ms) | **1084** (1079–1108; P90 1122; n=10) | **630** (628–634; P90 649; n=10) | 0,58 × · menos en Presto |
| Arranque en frío: procesador asentado (ms) | **4635** (3744–6777; P90 9647; n=10) | **772** (667–1145; P90 2012; n=10) | 0,17 × · menos en Presto |
| Arranque en frío: procesador gastado hasta asentarse (s) | **4,06** (3,89–4,53; P90 4,90; n=10) | **0,67** (0,64–0,77; P90 0,90; n=10) | 0,16 × · menos en Presto |
| Arranque en caliente: ventana (ms) | **1073** (1066–1094; P90 1106; n=9) | **620** (620–627; P90 629; n=9) | 0,58 × · menos en Presto |
| Arranque en caliente: procesador asentado (ms) | **4149** (3652–7400; P90 9131; n=9) | **638** (635–736; P90 974; n=9) | 0,15 × · menos en Presto |
| Arranque en caliente: procesador gastado hasta asentarse (s) | **3,98** (3,76–4,43; P90 4,53; n=9) | **0,64** (0,63–0,66; P90 0,70; n=9) | 0,16 × · menos en Presto |
| Memoria recién abierta, solo la app (MB) | **373** (371–375; P90 377; n=4) | **64,4** (64,2–64,5; P90 64,6; n=4) | 0,17 × · pocas pasadas para afirmarlo |
| Memoria recién abierta, app y procesos propios (MB) | **434** (431–435; P90 437; n=4) | **66,6** (66,3–66,7; P90 66,8; n=4) | 0,15 × · pocas pasadas para afirmarlo |
| Memoria recién abierta, con servicios del sistema (MB) | **493** (491–495; P90 497; n=4) | **66,6** (66,3–66,7; P90 66,8; n=4) | 0,14 × · pocas pasadas para afirmarlo |
| Memoria tras el primer minuto, solo la app (MB) | **277** (266–288; P90 292; n=4) | **64,3** (64,0–64,4; P90 64,5; n=4) | 0,23 × · pocas pasadas para afirmarlo |
| Memoria tras el primer minuto, app y procesos propios (MB) | **312** (299–323; P90 326; n=4) | **66,4** (66,1–66,5; P90 66,6; n=4) | 0,21 × · pocas pasadas para afirmarlo |
| Memoria tras el primer minuto, con servicios del sistema (MB) | **371** (359–383; P90 386; n=4) | **66,4** (66,1–66,5; P90 66,6; n=4) | 0,18 × · pocas pasadas para afirmarlo |
| Memoria al final, solo la app (MB) | **257** (251–264; P90 266; n=4) | **78,9** (78,7–79,0; P90 79,1; n=4) | 0,31 × · pocas pasadas para afirmarlo |
| Memoria al final, app y procesos propios (MB) | **295** (290–301; P90 303; n=4) | **108** (108–108; P90 109; n=4) | 0,37 × · pocas pasadas para afirmarlo |
| Memoria al final, con servicios del sistema (MB) | **355** (350–361; P90 363; n=4) | **108** (108–108; P90 109; n=4) | 0,31 × · pocas pasadas para afirmarlo |
| Primer minuto: procesador, todo sumado (% de un núcleo) | **3,41** (2,90–3,76; P90 3,82; n=4) | **0,16** (0,16–0,18; P90 0,20; n=4) | 0,05 × · pocas pasadas para afirmarlo |
| Primer minuto: despertares por segundo | **5,72** (5,05–6,02; P90 6,20; n=4) | **0,50** (0,46–0,52; P90 0,57; n=4) | 0,09 × · pocas pasadas para afirmarlo |
| Reposo detrás: procesador, todo sumado (% de un núcleo) | **0,17** (0,15–0,20; P90 0,21; n=4) | **0,02** (0,02–0,02; P90 0,03; n=4) | 0,12 × · pocas pasadas para afirmarlo |
| Reposo detrás: despertares por segundo | **2,07** (2,03–2,27; P90 2,61; n=4) | **0,23** (0,20–0,26; P90 0,28; n=4) | 0,11 × · pocas pasadas para afirmarlo |
| Reposo delante: procesador, todo sumado (% de un núcleo) | **12,2** (12,1–12,2; P90 12,2; n=4) | **22,3** (22,1–22,4; P90 22,5; n=4) | 1,83 × · pocas pasadas para afirmarlo |
| Reposo delante: despertares por segundo | **62,7** (62,6–62,8; P90 63,0; n=4) | **61,6** (61,5–61,7; P90 61,9; n=4) | 0,98 × · pocas pasadas para afirmarlo |
| Hilos, todo sumado | **40,5** (39,8–41,2; P90 41,7; n=4) | **5,50** (5,00–6,00; P90 6,00; n=4) | 0,14 × · pocas pasadas para afirmarlo |
| Tamaño en disco (MB) | 62,8 | 28,6 | 0,46 × |

El arranque tras reiniciar el Mac está sin medir.

**Dónde pierde Presto:** en reposo y delante, 22,3 % de un núcleo contra 12,2 %. En ese rato WindowServer, que es quien pinta, gastaba alrededor de un 45 % de un núcleo con Presto y un 24 % con Música. La causa probable es que Presto mueve más ilustraciones dinámicas a la vez en Inicio; no se han contado las de Música.

Memoria por proceso, tras el primer minuto:

| App | Proceso | Por qué cuenta | MB (mediana) | Antes de abrir la app |
| --- | --- | --- | --- | --- |
| Música | Music | la app | 277 | no existía |
| Música | AMPLibraryAgent | servicio del sistema de su lista | 44,4 | ya vivía, con 44,5 MB |
| Música | VTDecoderXPCService | trabaja por su cuenta | 31,2 | no existía |
| Música | AMPArtworkAgent | servicio del sistema de su lista | 11,4 | ya vivía, con 11,4 MB |
| Música | AMPDeviceDiscoveryAgent | servicio del sistema de su lista | 3,70 | ya vivía, con 3,73 MB |
| Música | SetStoreUpdateService | trabaja por su cuenta | 2,63 | no existía |
| Presto | Presto | la app | 64,3 | no existía |
| Presto | AMPLibraryAgent | **no se suma**: vigilado | 44,4 | ya vivía, con 44,5 MB |
| Presto | AMPArtworkAgent | **no se suma**: vigilado | 11,4 | ya vivía, con 11,4 MB |
| Presto | AMPDeviceDiscoveryAgent | **no se suma**: vigilado | 3,70 | ya vivía, con 3,70 MB |
| Presto | SetStoreUpdateService | trabaja por su cuenta | 2,15 | no existía |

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
