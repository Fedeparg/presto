# Fase 6: rendimiento y pulido

Rama: `fase-6-rendimiento` (sale de `main` con las fases 1 a 4). Experimento aparte: `experimento/fase-6-paginas-vivas`.

## Objetivo

Acercar a sus presupuestos lo que la fase 1 dejó fuera de ellos, sin gastar memoria:

| Medida | Presupuesto | Al empezar la fase |
| --- | --- | --- |
| Arranque con caché, Inicio pintado | < 400 ms | 437–476 ms |
| Volver a una sección ya visitada | < 50 ms | 41–101 ms (Inicio, la peor) |
| Clic → suena, primera canción | lo menos posible | 1,35–1,5 s |
| Memoria total sonando | < 150 MB | 110 MB |

## Resumen para quien tenga prisa

1. **La primera canción suena en 0,1 s en vez de 1,35 s** si el ratón llevaba un momento encima de la fila. Es la mejora grande de la fase.
2. **El arranque y la navegación no han bajado.** Con un muestreador propio se ve que el tiempo es de AppKit y SwiftUI construyendo ventana y páginas; el código de Presto no llega al 4 %. La única forma medida de bajar la navegación (conservar páginas creadas) cuesta 24 MB y se ha descartado.
3. **La app suelta memoria cuando el sistema avisa** de que queda poca.
4. Quedan dos herramientas para seguir midiendo: el muestreador (`PRESTO_PROFILE`) y el banco de navegación (`PRESTO_SELFTEST_ONLY=nav`).

## Decisiones y por qué

### Un muestreador dentro de la app

Para saber en qué se va el tiempo hace falta ver la pila del hilo principal. Las herramientas del sistema (`sample`, Instruments, `lldb`) se adjuntan desde fuera y piden una autorización; una de ellas dejó colgado un diálogo del sistema en la fase 1.

`MainThreadProfiler` hace lo mismo desde dentro: un hilo aparte detiene el principal cada medio milisegundo, copia su pila y lo reanuda. Solo trabaja mientras hay una medida abierta (`page.paint`, `launch.profile`), y no existe si no se pide.

- `PRESTO_PROFILE=/ruta/informe.txt` junto a `PRESTO_MEASURE` (app real) o `PRESTO_SELFTEST=1` (interfaz de prueba).
- Deja el informe (funciones ordenadas por tiempo propio y por tiempo incluido) y un `.folded`, una pila por línea, para un gráfico de llamas.
- **Para quitarlo:** borrar `MainThreadProfiler.swift` y sus tres llamadas.

### Medir procesador además de reloj

Con otros procesos compilando a la vez, el reloj engaña. Cada medida guarda ahora también el procesador que gastó su hilo (`cpuMilliseconds`).

Se comprobó además si la pantalla bloqueada inflaba las medidas mandando el hilo principal a los núcleos de bajo consumo. No: el mismo cálculo tarda 115 ms en el hilo principal, 112 ms en un hilo de máxima prioridad y 250 ms en uno de fondo.

### Qué dice el perfil de la navegación

Volver a una sección cuesta 40–55 ms en la interfaz de prueba y 41–101 ms en la app real. El perfil (4.605 muestras sobre 70 cambios de página) no tiene ningún punto caliente:

- **No es el código de Presto.** Ninguna función propia pasa del 1,2 %.
- **No son las tarjetas.** Inicio construye 17 tarjetas, Álbumes 15 y Canciones 16 filas. Cambiándolas por rectángulos grises, Inicio baja solo de ~53 a ~35 ms y Álbumes de ~45 a ~24 ms.
- **No es el `ScrollView`.** Una página con solo un `ScrollView` vacío cuesta lo mismo que una vacía del todo.
- **Hay un suelo de unos 18–25 ms** aunque la página nueva esté vacía: desmontar la anterior (~20 % del tiempo), actualizar la selección de la barra lateral (~12 %) y la pasada de diseño y pintado de la ventana.

Es decir: el coste está repartido por SwiftUI. Bajar de ahí pide un cambio de estructura, no un arreglo.

### Experimento descartado: conservar las páginas creadas

Si construir es lo caro, no construir. Se probó a dejar creadas, ocultas, las cinco últimas páginas.

| | Antes | Con páginas vivas |
| --- | --- | --- |
| Volver a una sección (interfaz de prueba) | 40–55 ms | 18–21 ms |
| La sección se dejó con scroll | 47–57 ms | 29–34 ms |
| Memoria de la app real tras navegar | 47 MB | **71 MB** |
| Procesador por cambio de canción | 19,8 ms | 49,8 ms |

Se descarta: 24 MB por 25 ms es mal negocio con un tope de 150 MB, y las páginas ocultas siguen reaccionando a lo que suena. Está entero, con su documento, en la rama `experimento/fase-6-paginas-vivas` ([experimento-paginas-vivas.md](experimento-paginas-vivas.md)).

### Qué dice el perfil del arranque

De los 437–476 ms:

| Tramo | Tiempo | Qué es |
| --- | --- | --- |
| Hasta el código de la app | ~67 ms | Carga del ejecutable. 17 ms son el relanzamiento que pone el asignador en modo compacto (ahorra 33 MB; ver la fase 1) |
| Hasta la ventana | ~200 ms | AppKit y SwiftUI: crear la aplicación (12 %), los menús (6 %), la ventana (13 %) |
| Hasta el contenido | ~175 ms | Primera pasada de diseño y pintado, y la lista de la barra lateral (6 %) |

Lo propio (abrir la base de datos y montar el entorno) es el 4 %. No se ha encontrado nada que recortar sin cambiar SwiftUI por AppKit en la ventana. Declarar el modo compacto en `Info.plist` ahorraría los 17 ms, pero ya se probó en la fase 1 y el sistema a veces se negaba a abrir la app tras recompilar.

### Preparar la canción con el ratón encima

El motor ya sabía preparar una canción sin reproducirla (fase 2, `PlayerEngine.prepare`), pero nadie se lo pedía. Ahora lo piden las filas y las tarjetas de canción al pasar el ratón.

- A los 120 ms de estar sobre una fila se pide su permiso de reproducción y se deja cargada. Pasar deprisa por muchas filas solo prepara la última.
- No cambia lo que suena, ni la cola que se ve, ni la barra.
- Si ya suena algo, la preparada se cuela como siguiente en la cola del sistema (no en la visible) y caduca a los 12 s.
- Salir de una fila cuando el ratón ya está en otra no cancela nada: los avisos de entrar y salir pueden llegar en cualquier orden.

**Para deshacerlo:** `PlayerCoordinator.preparesOnHover = false`.

**Lo que cuesta:**

- La primera preparación de la sesión arranca el servicio de audio del sistema: **67 MB desde que el ratón se posa en una canción**, no desde que se pulsa. El total (108–111 MB) es el mismo que al reproducir.
- Esa primera vez el hilo principal queda ocupado hasta 234 ms seguidos, una vez por sesión. Antes ese parón ocurría al pulsar, escondido tras pintar la barra; ahora ocurre al posar el ratón. **Decisión a validar con la pantalla encendida:** si se nota al mover el ratón, la alternativa es arrancar el servicio a los pocos segundos de abrir la app, a cambio de tener siempre esos 67 MB.

### Soltar memoria cuando el sistema avisa

`MemoryPressureWatcher` escucha los avisos de memoria del sistema:

- Aviso normal: carátulas decodificadas (hasta 20 MB) y páginas montadas que nadie mira.
- Aviso grave: además, las cachés de SQLite.

Todo se vuelve a leer del disco en milisegundos y lo que está en pantalla no se toca.

## Mediciones

Mac silenciado, pantalla bloqueada, canción más reciente del historial (`Scripts/playback-check.sh`):

| | Sin preparar | Preparada (3 s con el ratón encima) | Pulsando a los 400 ms |
| --- | --- | --- | --- |
| Clic → suena | 1.351 ms | **102 ms** | 1.103 ms |
| Clic → la barra enseña la canción | 11 ms | 1 ms | 0 ms |
| Lo que tarda en prepararse | | 1.244 ms | |
| Memoria antes de pulsar | 42 MB | 108 MB | 41 MB |
| Memoria sonando | 111 MB | 109 MB | 110 MB |

Una ejecución de cada caso, para no tocar más el historial de escucha.

## Pruebas

- 7 del coordinador para la preparación: no cambia barra ni cola, pulsar la preparada no vuelve a cargar la cola, solo se prepara la última, el orden de los avisos del ratón, salir antes de tiempo, preparar mientras suena, y que una fila no reproducible no arranca el motor.
- 5 de los avisos de memoria: qué se suelta en cada nivel, que la página que se mira se conserva y que las soltadas vuelven del disco.

## Sin comprobar

- **Todo lo de ratón de verdad.** Con la pantalla bloqueada el sistema no manda avisos de ratón: la preparación se ha probado llamándola desde código y con el reproductor de mentira. Falta ver que posar el ratón sobre una fila la prepara y que el parón de la primera vez no se nota.
- **Si preparar una canción aparece en algún sitio del sistema** (el control «Ahora suena» del centro de control, las teclas multimedia). No debería cambiar el historial, porque no llega a sonar, pero no se ha mirado.
- **Un aviso de memoria real.** Simularlo pide permisos de administrador. La lógica está probada; el aviso del sistema, no.
- **Los tiempos de navegación con la pantalla encendida.** Todo se ha medido bloqueada.

## Pendiente

Por orden de lo que creo que más rinde:

1. **Medir con la pantalla encendida.** Es lo primero: puede que los 40–100 ms sean otros.
2. **Preparar también desde el botón de reproducir de un álbum o una playlist** (ahora, las filas y las tarjetas de canción).
3. **Barra lateral propia** en vez de `List`: su actualización es un 12 % de cada navegación y un 6 % del arranque.
4. **Listas y rejillas en AppKit** (`NSCollectionView`): es lo que haría falta para bajar de verdad la construcción de páginas. Trabajo grande.
5. **Enseñar los errores de reproducción** en la interfaz.
